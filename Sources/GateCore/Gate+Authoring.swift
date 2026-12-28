import SwiftDiagnostics
import SwiftSyntax

extension Gate {
    package static let builtInModels: Set<String> = [Vocabulary.model, "PortModel"]
    package static let modelHostMessage = "@TLAModel requires a struct."

    package static func modelAttribute(
        in declaration: some DeclGroupSyntax, names: Set<String> = Gate.builtInModels
    ) -> AttributeSyntax? {
        declaration.attributes.lazy.compactMap { $0.as(AttributeSyntax.self) }.first { names.contains(attributeName($0) ?? "") }
    }

    /// The macro may be invoked under a custom name. It always supplies a model at the root.
    package static func invalidModelHost(in declaration: some DeclGroupSyntax) -> (any DeclGroupSyntax)? {
        guard declaration.is(StructDeclSyntax.self) else { return declaration }
        var groups: [any DeclGroupSyntax] = [declaration]
        while let group = groups.popLast() {
            if modelAttribute(in: group) != nil, !group.is(StructDeclSyntax.self) { return group }
            for member in group.memberBlock.members {
                if let nested = member.decl.asProtocol(DeclGroupSyntax.self) { groups.append(nested) }
            }
        }
        return nil
    }

    /// The authoring checks shared by the macro and the module reader. Swift diagnostics retain the
    /// author's syntax so the macro can offer fixes at the original tokens.
    /// `nestedInModel` is true for a model declared inside another model. The outer
    /// model's machine sets this model's state, so a stored `var` there needs `fileprivate(set)`, not `private(set)`.
    package static func authoringDiagnostics(
        in model: StructDeclSyntax, nestedInModel: Bool = false, modelNames: Set<String> = Gate.builtInModels
    ) -> [SwiftDiagnostics.Diagnostic] {
        authoring(in: model, nestedInModel: nestedInModel, modelNames: modelNames).issues
    }

    /// Independent macro callbacks see their own syntax tree. Use the same
    /// process walk there as in a full declaration check.
    package static func processReceivers(in model: StructDeclSyntax) -> Set<SyntaxIdentifier> {
        var pass = Pass(model: model, nestedInModel: false, modelNames: builtInModels)
        _ = pass.processMethods()
        return Set(pass.receivers.map(\.id))
    }

    static func authoring(
        in model: StructDeclSyntax, nestedInModel: Bool, modelNames: Set<String> = Gate.builtInModels,
        parameters: TypeParameters? = nil
    ) -> (issues: [SwiftDiagnostics.Diagnostic], awaited: [String: Set<String>], receivers: [Int: String]) {
        var pass = Pass(model: model, nestedInModel: nestedInModel, modelNames: modelNames)
        pass.run(parameters: parameters)
        // The engine expands a detached declaration. Receiver identifiers belong to the
        // gate's folded tree, but their byte offsets within the model survive both operations.
        let start = model.positionAfterSkippingLeadingTrivia.utf8Offset
        var sites: [Int: String] = [:]
        for token in pass.receivers {
            sites[token.positionAfterSkippingLeadingTrivia.utf8Offset - start] = token.spelling
        }
        return (pass.found.sorted { $0.position < $1.position }, pass.awaited, sites)
    }

    /// Calls that read a hidden input: time, randomness, the environment, files, the network, other threads, or
    /// the console. The checker never sees these values, so a step that reads one can do what no checked step did.
    ///
    /// The list is not complete and cannot be. Comparing the exported module with TLC is the backstop.
    fileprivate static let hiddenInputs: Set<String> = [
        "Date", "UUID", "random", "randomElement", "shuffled", "shuffle", "SystemRandomNumberGenerator",
        "arc4random", "arc4random_uniform", "ProcessInfo", "getenv", "FileManager", "FileHandle", "URLSession",
        "UserDefaults", "NotificationCenter", "DispatchQueue", "DispatchTime", "Thread", "Task", "print", "printValue",
        "readLine", "CFAbsoluteTimeGetCurrent", "clock_gettime", "time", "mach_absolute_time",
        "ContinuousClock", "SuspendingClock"
    ]

    /// Names that reach memory Swift does not check. Any identifier that starts with `Unsafe` or `withUnsafe`
    /// counts too.
    fileprivate static let unsafeNames: Set<String> = ["Unmanaged", "withoutActuallyEscaping", "unowned", "unsafe"]

    package enum AuthoringRule: String, CaseIterable, Sendable {
        case oldWord = "renamed-model-word"
        case mutatingAccess = "mutating-method-access"
        case settableState = "settable-state"
        case staticStoredVar = "static-stored-var"
        case sharedPropertyName = "shared-property-name"
        case referenceState = "reference-type-state"
        case nestedReferenceType = "nested-reference-type"
        case processAccess = "process-access"
        case procedure = "process-procedure"
        case outputBetweenSteps = "output-between-steps"
        case actionCallsAction = "action-calls-action"
        case unsafeConstruct = "unsafe-construct"
        case hiddenInput = "hidden-input"
        case openDeclaration = "open-declaration"
        case unorderedIteration = "unordered-iteration"
        case unmarkedStep = "unmarked-step"
        case stepPlacement = "step-placement"
        case unawaitedStep = "unawaited-step"
        case stepCall = "step-call"
        case startingValuePlacement = "starting-value-placement"
        case assertionSite = "assertion-site"
    }

    package struct AuthoringMessage: DiagnosticMessage {
        package let rule: AuthoringRule
        package let message: String
        package var diagnosticID: MessageID { MessageID(domain: "SwiftTLA", id: rule.rawValue) }
        package var severity: DiagnosticSeverity { .error }
    }

    fileprivate struct AuthoringFix: FixItMessage {
        let message: String
        var fixItID: MessageID { MessageID(domain: "SwiftTLA", id: "authoring-restriction-fix") }
    }
}

// MARK: - The pass

private struct Pass {
    let model: StructDeclSyntax
    let nestedInModel: Bool
    let modelNames: Set<String>
    var found: [SwiftDiagnostics.Diagnostic] = []
    var awaited: [String: Set<String>] = [:]
    var receivers: [TokenSyntax] = []
    private(set) var allowed: Set<SyntaxIdentifier> = []
    private var withoutAwaits: Set<SyntaxIdentifier> = []

    private var functions: [FunctionDeclSyntax] {
        model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
    }

    private var actionNames: Set<String> {
        Set(functions.filter { marked($0.attributes, "Action") }.map { $0.name.spelling })
    }

    mutating func run(parameters: Gate.TypeParameters? = nil) {
        if let old = Gate.oldWord(in: model) { report(.oldWord, at: old.call.calledExpression, old.message) }
        let awaited = processMethods()
        // A well-placed `@Step` keeps the rules of a step even when nothing awaits it.
        let awaitedIDs = Set(awaited.map(\.id))
        let steps = awaited + functions.filter { isWellPlacedStep($0) && !awaitedIDs.contains($0.id) }
        checkMethods(skipping: Set(steps.map(\.id)))
        checkStoredState()
        checkPropertyNames()
        checkReferenceTypes()
        checkProcess(steps)
        checkActionCalls(steps)
        checkUnsafe()
        checkNames(parameters)
        checkUnorderedIteration(steps)
        checkStepMarks(awaited)
        checkStepCalls()
        checkStartingValues()
        checkAssertionSites(steps)
    }

    /// The machine checks a turn's assertions before it runs the author's step, so it must find every one.
    private mutating func checkAssertionSites(_ steps: [FunctionDeclSyntax]) {
        for step in steps where !isAsync(step) && !marked(step.attributes, "Process") {
            if let refused = TurnSites.refusal(in: step, of: model) { report(.assertionSite, at: refused.node, refused.message) }
        }
    }

    private mutating func report(
        _ rule: Gate.AuthoringRule, at node: some SyntaxProtocol, _ message: String, fixIt: FixIt? = nil
    ) {
        found.append(SwiftDiagnostics.Diagnostic(node: Syntax(node), message: Gate.AuthoringMessage(rule: rule, message: message),
            fixIts: fixIt.map { [$0] } ?? []))
    }

    // MARK: Rule 1: only an @Action may be a mutating method that is not private.

    private mutating func checkMethods(skipping steps: Set<SyntaxIdentifier>) {
        for function in functions where has(function.modifiers, "mutating") && !marked(function.attributes, "Action")
            && !steps.contains(function.id) && !isPrivate(function.modifiers) {
            let name = function.name.text
            report(.mutatingAccess, at: function.name,
                "`\(name)` is a mutating method that is not an @Action, so code outside the model can change its state "
                    + "in a way the checker never saw. Mark it `private`, or make it an @Action.",
                fixIt: makePrivate(function.modifiers, before: function.funcKeyword))
        }
    }

    // MARK: Rule 2: stored state is not settable from outside.

    private mutating func checkStoredState() {
        for member in model.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self), variable.bindingSpecifier.tokenKind == .keyword(.var)
            else { continue }
            let name = variable.bindings.first?.pattern.trimmedDescription ?? "this property"
            if has(variable.modifiers, "static") || has(variable.modifiers, "class") {
                guard variable.bindings.contains(where: Gate.isStored) else { continue }
                let fix = variable.bindings.allSatisfy({ $0.initializer != nil && $0.accessorBlock == nil })
                    ? FixIt(message: Gate.AuthoringFix(message: "Declare it `static let`"), changes: [
                        .replace(oldNode: Syntax(variable.bindingSpecifier),
                            newNode: Syntax(variable.bindingSpecifier.with(\.tokenKind, .keyword(.let))))
                    ]) : nil
                report(.staticStoredVar, at: variable.bindingSpecifier,
                    "`static var \(name)` is a hidden input: the checker never sees it change. "
                        + "Declare it `static let`, or move the value into the model's state.", fixIt: fix)
                continue
            }
            // `@Linked` locks the getter and gives no setter: nothing outside can set the member.
            if marked(variable.attributes, "Linked") {
                continue
            }
            // `@Service` gives the property only a getter, which the model never runs.
            if marked(variable.attributes, Vocabulary.service) {
                continue
            }
            // A computed property with a setter changes state just as a stored `var` does.
            let settable = variable.bindings.contains { Gate.isStored($0) || hasSetter($0) }
            guard settable, !isPrivate(variable.modifiers), !hasPrivateSetter(variable.modifiers) else { continue }
            let setter = nestedInModel ? "fileprivate(set)" : "private(set)"
            report(.settableState, at: variable.bindings.first.map { Syntax($0.pattern) } ?? Syntax(variable),
                "`\(name)` can be set from outside the model, which changes its state without a checked step. "
                    + "Declare it `\(setter) var \(name)`.",
                fixIt: restrictSetter(variable, to: setter))
        }
    }

    /// Swift tells `Self.count` from `count`. The exported module has one definition for each name.
    private mutating func checkPropertyNames() {
        var constants: Set<String> = []
        var names: [TokenSyntax] = []
        for member in model.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
            let declared = variable.bindings.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier }
            if has(variable.modifiers, "static") { constants.formUnion(declared.map(\.spelling)) } else { names += declared }
        }
        for name in names where constants.contains(name.spelling) {
            report(.sharedPropertyName, at: name,
                "`\(name.text)` is also the name of a static property of this model. Give them different names.")
        }
    }

    // MARK: Rule 3: no reference types in stored state.

    private mutating func checkReferenceTypes() {
        let declared = NestedDeclarations(model: model, modelNames: modelNames)
        for reference in declared.referenceTypes {
            let kind = reference.is(ActorDeclSyntax.self) ? "an actor" : "a class"
            guard let name = reference.asProtocol(NamedDeclSyntax.self)?.name else { continue }
            report(.nestedReferenceType, at: name,
                "`\(name.text)` is \(kind) inside a model, and its instances are shared references that the checker "
                    + "treats as values. Declare it as a struct or an enum.")
        }
        let classNames = Set(declared.referenceTypes.compactMap { $0.asProtocol(NamedDeclSyntax.self)?.name.text })
        for variable in declared.storedVariables {
            if variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.weak) }) {
                report(.referenceState, at: variable.bindingSpecifier,
                    "A `weak` property holds a reference that the checker cannot follow. Store a value, such as an "
                        + "identifier of the other part, instead.")
                continue
            }
            for binding in variable.bindings where Gate.isStored(binding) {
                let name = binding.pattern.trimmedDescription
                if let type = binding.typeAnnotation?.type {
                    checkStoredType(type, named: name, classes: classNames)
                } else if let value = binding.initializer?.value, value.is(ClosureExprSyntax.self) {
                    reportClosure(at: value, named: name)
                }
            }
        }
        for parameter in declared.casePayloads {
            checkStoredType(parameter.type, named: parameter.firstName?.text ?? "this case's payload", classes: classNames)
        }
    }

    private mutating func checkStoredType(_ type: TypeSyntax, named name: String, classes: Set<String>) {
        let parts = TypeParts(type)
        if let closure = parts.function {
            reportClosure(at: closure, named: name)
        } else if let reference = parts.names.first(where: { ["AnyObject", "AnyClass"].contains($0.text) || classes.contains($0.text) }) {
            report(.referenceState, at: reference,
                "`\(name)` stores a reference type, so two copies of the model share one object that the checker "
                    + "treats as two values. Store a struct or an enum instead.")
        }
    }

    private mutating func reportClosure(at node: some SyntaxProtocol, named name: String) {
        report(.referenceState, at: node,
            "`\(name)` stores a closure, and the checker cannot compare or copy what the closure captures. "
                + "Store a value instead, such as an enum case that names the behavior.")
    }

    // MARK: Rule 4: the process function, its steps and its procedures are private.

    /// The `@Process` function and every method it awaits, directly or through an async method (a procedure).
    mutating func processMethods() -> [FunctionDeclSyntax] {
        let processes = functions.filter { marked($0.attributes, "Process") }
        guard !processes.isEmpty else { return [] }
        let instance = functions.filter { !has($0.modifiers, "static") && !marked($0.attributes, "Action") }
        let byName = Dictionary(grouping: instance) { $0.name.spelling }
        var result: [FunctionDeclSyntax] = []
        var seen: Set<SyntaxIdentifier> = []
        var work = processes
        while let next = work.popLast() {
            guard seen.insert(next.id).inserted else { continue }
            result.append(next)
            let awaitsInside = next.signature.effectSpecifiers?.asyncSpecifier != nil || marked(next.attributes, "Process")
            guard awaitsInside, let body = next.body else { continue }
            let calls = Gate.AwaitedCalls(in: body)
            if !has(next.modifiers, "mutating"), let request = calls.output,
               (try? Gate.outputDeclaration(in: model, names: modelNames)) != nil {
                report(.outputBetweenSteps, at: request, "Request an output inside a step. Code between steps is only order.")
            }
            // Swift type-checks every lexical await. Only reachable turns require a return wire.
            for call in calls.linked {
                if let token = call.receiver { receivers.append(token) }
            }
            // The local call graph omits linked receivers. Both kinds suspend a procedure.
            if calls.calls.isEmpty { withoutAwaits.insert(next.id) }
            allowed.formUnion(calls.calls)
            awaited[next.name.spelling, default: []].formUnion(calls.names)
            for name in calls.names { work += byName[name] ?? [] }
        }
        return result
    }

    private mutating func checkProcess(_ steps: [FunctionDeclSyntax]) {
        let procedures = steps.filter { isAsync($0) && !marked($0.attributes, "Process") && !marked($0.attributes, "Step") }
        if !procedures.isEmpty {
            let declarations = Dictionary(grouping: functions) { $0.name.spelling }
            // The process reader diagnoses a missing return-await at the returning procedure itself.
            let empty = Set(procedures.filter {
                $0.signature.returnClause == nil && withoutAwaits.contains($0.id)
            }.map { $0.name.spelling })
            for procedure in procedures where declarations[procedure.name.spelling]?.count != 1 {
                report(.procedure, at: procedure.signature, "A procedure is an async instance method with one definition.")
            }
            for caller in steps where isAsync(caller) {
                guard let names = awaited[caller.name.spelling], let body = caller.body else { continue }
                if !names.isDisjoint(with: empty) {
                    report(.procedure, at: body, "A procedure awaits only the model's synchronous steps and other procedures.")
                }
            }
        }
        for function in steps where !isPrivate(function.modifiers) {
            let what: String
            if marked(function.attributes, "Process") {
                what = "function"
            } else if function.signature.effectSpecifiers?.asyncSpecifier != nil {
                what = "procedure"
            } else {
                what = "@Step"
            }
            let owner = what == "@Step" ? "The" : "The process"
            report(.processAccess, at: function.name,
                "\(owner) \(what) `\(function.name.text)` is not private, so code outside the model can run it out "
                    + "of turn. Mark it `private`.",
                fixIt: makePrivate(function.modifiers, before: function.funcKeyword))
        }
    }

    // MARK: Rule 4b: a step carries `@Step`, and only the process awaits it.

    /// A `@Step` on a synchronous instance method that is not an `@Action`.
    private func isWellPlacedStep(_ function: FunctionDeclSyntax) -> Bool {
        marked(function.attributes, "Step") && !marked(function.attributes, "Action") && !has(function.modifiers, "static")
            && !has(function.modifiers, "class") && function.signature.effectSpecifiers?.asyncSpecifier == nil
    }

    /// Every synchronous method the process awaits carries `@Step`, and every `@Step` is a synchronous instance method
    /// that the process awaits.
    private mutating func checkStepMarks(_ processMethods: [FunctionDeclSyntax]) {
        let awaitedSteps = processMethods.filter { !marked($0.attributes, "Process") && !isAsync($0) }
        for function in awaitedSteps where !marked(function.attributes, "Step") {
            let name = function.name.text
            report(.unmarkedStep, at: function.name, "`\(name)` is awaited by the process, so it is a step. Mark it `@Step`.",
                fixIt: insert("@Step ", before: function.modifiers.first?.name ?? function.funcKeyword,
                    message: Gate.AuthoringFix(message: "Mark it `@Step`")))
        }
        let hasProcess = functions.contains { marked($0.attributes, "Process") }
        let awaitedNames = Set(awaitedSteps.map { $0.name.spelling })
        for function in functions {
            guard let mark = attribute(function.attributes, "Step") else { continue }
            let name = function.name.text
            if marked(function.attributes, "Action") {
                report(.stepPlacement, at: mark, "`\(name)` is both an @Action and a @Step. The application sends an @Action, "
                    + "and only the process awaits a step. Remove one of the two marks.")
            } else if has(function.modifiers, "static") || has(function.modifiers, "class") {
                report(.stepPlacement, at: mark, "`\(name)` is static, and a step is an instance method that changes the "
                    + "model. Remove `static`, or remove @Step.")
            } else if isAsync(function) {
                report(.stepPlacement, at: mark, "`\(name)` is async, so it is a procedure, not a step. A step is a "
                    + "synchronous method. Remove @Step.")
            } else if !hasProcess {
                report(.stepPlacement, at: mark, "`\(name)` is marked @Step, but this model has no @Process to await it. "
                    + "Remove @Step, or add a @Process.")
            } else if !awaitedNames.contains(function.name.spelling) {
                report(.unawaitedStep, at: mark, "No process awaits the step `\(name)`. Await it in the @Process function "
                    + "or a procedure, or remove @Step.")
            }
        }
    }

    /// A step runs as one turn of the process, so only an `await` in the process function or in a procedure calls it.
    private mutating func checkStepCalls() {
        let steps = Set(functions.filter { marked($0.attributes, "Step") }.map { $0.name.spelling })
        guard !steps.isEmpty else { return }
        let calls = ModelCalls(root: model)
        calls.walk(model)
        for call in calls.calls where steps.contains(call.name) && !allowed.contains(call.node.id) {
            report(.stepCall, at: call.node, "A step can only be awaited by the process. To share code, make this a plain func.")
        }
    }

    // MARK: Rule 5: an action, a step or a procedure does not call an action, directly or through helpers.
    //
    // Only an action of the model itself counts: `mute()` or `self.mute()`. An action of a member the model holds,
    // `right.mute()`, is the member's step taken inside this one, and the checked model takes it the same way.
    // A helper is any other method of the model. A helper that the action, step or procedure calls, at any depth,
    // runs inside the same step, so an action it calls is refused too.

    private mutating func checkActionCalls(_ steps: [FunctionDeclSyntax]) {
        let actions = actionNames
        guard !actions.isEmpty else { return }
        let callers: [(FunctionDeclSyntax, String)] = functions.filter { marked($0.attributes, "Action") }.map { ($0, "@Action") }
            + steps.map { ($0, "process step") }
        let rooted = Set(callers.map { $0.0.id })
        let helpers = Dictionary(grouping: functions.filter { !rooted.contains($0.id) && !marked($0.attributes, "Action") }) {
            $0.name.spelling
        }
        var reported: Set<SyntaxIdentifier> = []
        for (caller, kind) in callers {
            // The helpers this caller reaches, each with the helper that called it, and the calls in each body.
            var reached: Set<SyntaxIdentifier> = [caller.id]
            var work: [(function: FunctionDeclSyntax, via: String?)] = [(caller, nil)]
            while let (function, via) = work.popLast() {
                guard let body = function.body else { continue }
                let calls = OwnCalls(viewMode: .sourceAccurate)
                calls.walk(body)
                for call in calls.calls {
                    if actions.contains(call.name) {
                        guard reported.insert(call.node.id).inserted else { continue }
                        report(.actionCallsAction, at: call.node, Self.actionCallMessage(
                            caller: caller.name.text, kind: kind, helper: via.map { _ in function.name.text }, action: call.name))
                        continue
                    }
                    for helper in helpers[call.name] ?? [] where reached.insert(helper.id).inserted {
                        work.append((helper, function.name.text))
                    }
                }
            }
        }
    }

    private static func actionCallMessage(caller: String, kind: String, helper: String?, action: String) -> String {
        let who = helper.map { "The helper `\($0)`, which the \(kind) `\(caller)` calls, directly or through other helpers," }
            ?? "The \(kind) `\(caller)`"
        return "\(who) calls the @Action `\(action)`, so one step of the shipped machine is two steps of the checked one. "
            + "Move the shared work into a private method that is not an @Action, and call that."
    }

    // MARK: Rule 6: no unsafe pointers or unchecked references.

    private mutating func checkUnsafe() {
        let tokens = ModelTokens(root: model, modelNames: modelNames)
        tokens.walk(model)
        for token in tokens.tokens {
            if case .stringSegment = token.tokenKind { continue }
            let text = token.text
            // `unsafe` covers `nonisolated(unsafe)`, an `unsafe` expression and `@unsafe`.
            guard text.hasPrefix("Unsafe") || text.hasPrefix("withUnsafe") || Gate.unsafeNames.contains(text)
            else { continue }
            report(.unsafeConstruct, at: token,
                "`\(text)` steps outside Swift's memory or concurrency checks, so the shipped model can do what the "
                    + "checker never saw. Write it with plain Swift values instead.")
        }
    }

    // MARK: Rule 7: no hidden inputs, and no walks over a Set or Dictionary in hash order.

    private mutating func checkNames(_ parameters: Gate.TypeParameters?) {
        let names = DeclaredNames(viewMode: .sourceAccurate)
        names.walk(model)
        if let parameters, parameters.isTemplate {
            let uses = PayloadUses(payloads: Set(parameters.values), declared: names.names)
            for field in model.memberBlock.members.compactMap({ $0.decl.as(VariableDeclSyntax.self) }) {
                uses.walk(field.bindings)
            }
            let fields = uses.opaque
            for function in functions {
                uses.opaque = fields
                uses.walk(function)
            }
            for (site, issue) in uses.issues { report(.openDeclaration, at: site, issue) }
        }
        let references = HiddenInputReferences(root: model, declared: names.names, modelNames: modelNames)
        references.walk(model)
        for reference in references.found {
            report(.hiddenInput, at: reference,
                "`\(reference.baseName.text)` reads a hidden input that the checker never sees, so the shipped model "
                    + "can take a step the checked model never took. Make the value an @Action parameter with "
                    + "`@In(domain)`, or choose with `try #oneOf(domain)`.")
        }
    }

    private mutating func checkUnorderedIteration(_ steps: [FunctionDeclSyntax]) {
        var unordered: Set<String> = []
        for member in model.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
            for binding in variable.bindings where Gate.isStored(binding) {
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.spelling else { continue }
                if let type = binding.typeAnnotation?.type, isUnordered(type) { unordered.insert(name) }
                if binding.typeAnnotation == nil, let value = binding.initializer?.value, isUnorderedValue(value) {
                    unordered.insert(name)
                }
            }
        }
        guard !unordered.isEmpty else { return }
        let bodies = functions.filter { marked($0.attributes, "Action") }.compactMap(\.body) + steps.compactMap(\.body)
        for body in bodies {
            let loops = UnorderedLoops(properties: unordered)
            loops.walk(body)
            for (sequence, name) in loops.found {
                report(.unorderedIteration, at: sequence,
                    "This loop walks `\(name)`, a Set, Dictionary or TotalMap, in hash order, which can differ between two equal "
                        + "values, so the step can differ from the one the checker took. Iterate a sorted copy, such as "
                        + "`\(name).sorted()` or `\(name).keys.sorted()`.")
            }
        }
    }

    // MARK: Rule 8: `#anyOf` gives the values a stored state property starts from.
    //
    // The word's own macro sees only the declarations around it, where a stored property and a computed one look the
    // same. Here the whole property is in view.

    private mutating func checkStartingValues() {
        for member in model.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
            let isStatic = has(variable.modifiers, "static") || has(variable.modifiers, "class")
            guard isStatic || !variable.bindings.allSatisfy(Gate.isStored) else { continue }
            let words = StartingValueWords(viewMode: .sourceAccurate)
            words.walk(variable)
            let name = variable.bindings.first?.pattern.trimmedDescription ?? "this property"
            let what = isStatic ? "a static property, which is not state" : "a computed property, which is not state"
            for word in words.found {
                report(.startingValuePlacement, at: word,
                    "`#anyOf` gives the values a state property starts from, and `\(name)` is \(what). Write it as the "
                        + "value of a stored property, `private(set) var ready = #anyOf(0...1)`, or in the model's `init`.")
            }
        }
    }

    // MARK: Fix-its

    /// Makes a declaration private: replaces a wider access keyword, or writes `private ` before the declaration.
    private func makePrivate(_ modifiers: DeclModifierListSyntax, before keyword: TokenSyntax) -> FixIt {
        let message = Gate.AuthoringFix(message: "Mark it `private`")
        if let wide = modifiers.first(where: { isWideAccess($0) && $0.detail == nil }) {
            return FixIt(message: message, changes: [
                .replace(oldNode: Syntax(wide.name), newNode: Syntax(wide.name.with(\.tokenKind, .keyword(.private))))
            ])
        }
        return insert("private ", before: modifiers.first?.name ?? keyword, message: message)
    }

    /// Restricts a property's setter: replaces a wider `(set)` access, or writes the restriction before the declaration.
    private func restrictSetter(_ variable: VariableDeclSyntax, to setter: String) -> FixIt {
        let message = Gate.AuthoringFix(message: "Declare it `\(setter)`")
        let keyword: Keyword = nestedInModel ? .fileprivate : .private
        if let wide = variable.modifiers.first(where: { isWideAccess($0) && $0.detail?.detail.text == "set" }) {
            return FixIt(message: message, changes: [
                .replace(oldNode: Syntax(wide.name), newNode: Syntax(wide.name.with(\.tokenKind, .keyword(keyword))))
            ])
        }
        return insert(setter + " ", before: variable.modifiers.first?.name ?? variable.bindingSpecifier, message: message)
    }

    private func insert(_ text: String, before token: TokenSyntax, message: Gate.AuthoringFix) -> FixIt {
        let position = token.positionAfterSkippingLeadingTrivia
        return FixIt(message: message, changes: [.replaceText(range: position..<position, with: text, in: Syntax(token))])
    }

    // MARK: Small readers

    private func marked(_ attributes: AttributeListSyntax, _ name: String) -> Bool {
        attribute(attributes, name) != nil
    }

    private func attribute(_ attributes: AttributeListSyntax, _ name: String) -> AttributeSyntax? {
        attributes.lazy.compactMap { $0.as(AttributeSyntax.self) }.first { attributeName($0) == name }
    }

    private func isAsync(_ function: FunctionDeclSyntax) -> Bool {
        function.signature.effectSpecifiers?.asyncSpecifier != nil
    }

    private func has(_ modifiers: DeclModifierListSyntax, _ name: String) -> Bool {
        modifiers.contains { $0.name.text == name }
    }

    private func isPrivate(_ modifiers: DeclModifierListSyntax) -> Bool {
        modifiers.contains { ["private", "fileprivate"].contains($0.name.text) && $0.detail == nil }
    }

    private func hasPrivateSetter(_ modifiers: DeclModifierListSyntax) -> Bool {
        modifiers.contains { ["private", "fileprivate"].contains($0.name.text) && $0.detail?.detail.text == "set" }
    }

    private func isWideAccess(_ modifier: DeclModifierSyntax) -> Bool {
        ["public", "package", "internal", "open"].contains(modifier.name.text)
    }

    private func hasSetter(_ binding: PatternBindingSyntax) -> Bool {
        guard case .accessors(let accessors)? = binding.accessorBlock?.accessors else { return false }
        return accessors.contains { $0.accessorSpecifier.tokenKind == .keyword(.set) }
    }

    private func isUnordered(_ type: TypeSyntax) -> Bool {
        if type.is(DictionaryTypeSyntax.self) { return true }
        if let optional = type.as(OptionalTypeSyntax.self) { return isUnordered(optional.wrappedType) }
        let name = type.as(IdentifierTypeSyntax.self)?.name.text ?? type.as(MemberTypeSyntax.self).flatMap {
            $0.baseType.trimmedDescription == "Swift" ? $0.name.text : nil
        }
        return name == "Set" || name == "Dictionary" || name == "TotalMap"
    }

    private func isUnorderedValue(_ value: ExprSyntax) -> Bool {
        if value.is(DictionaryExprSyntax.self) { return true }
        guard let call = value.as(FunctionCallExprSyntax.self) else { return false }
        let callee = call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ?? call.calledExpression
        let name = callee.as(DeclReferenceExprSyntax.self)?.baseName.text
        return name == "Set" || name == "Dictionary" || name == "TotalMap"
    }
}

private extension TokenSyntax {
    var spelling: String { identifier?.name ?? text }
}

func attributeName(_ attribute: AttributeSyntax) -> String? {
    if let name = attribute.attributeName.as(IdentifierTypeSyntax.self) { return name.name.spelling }
    guard let name = attribute.attributeName.as(MemberTypeSyntax.self),
        name.baseType.as(IdentifierTypeSyntax.self)?.name.spelling == "SwiftTLAMacros" else { return nil }
    return name.name.spelling
}

// MARK: - Visitors

/// The classes and actors declared anywhere inside the model, the stored properties of the model and of the structs
/// inside it, and the payloads of the enum cases inside it.
private final class NestedDeclarations: SyntaxVisitor {
    let root: StructDeclSyntax
    let modelNames: Set<String>
    var referenceTypes: [DeclSyntax] = []
    var storedVariables: [VariableDeclSyntax] = []
    var casePayloads: [EnumCaseParameterSyntax] = []

    init(model: StructDeclSyntax, modelNames: Set<String>) {
        self.modelNames = modelNames
        root = model
        super.init(viewMode: .sourceAccurate)
        walk(model)
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        if node.id != root.id, Gate.modelAttribute(in: node, names: modelNames) != nil { return .skipChildren }
        for member in node.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }) else { continue }
            storedVariables.append(variable)
        }
        return .visitChildren
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        referenceTypes.append(DeclSyntax(node))
        return .skipChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        referenceTypes.append(DeclSyntax(node))
        return .skipChildren
    }

    override func visit(_ node: EnumCaseParameterSyntax) -> SyntaxVisitorContinueKind {
        casePayloads.append(node)
        return .skipChildren
    }

    // A function body holds locals, not stored state.
    override func visit(_: CodeBlockSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_: AccessorBlockSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
}

/// A written type's function types and named types, at any depth.
private final class TypeParts: SyntaxVisitor {
    var function: FunctionTypeSyntax?
    var names: [TokenSyntax] = []

    init(_ type: TypeSyntax) {
        super.init(viewMode: .sourceAccurate)
        walk(type)
    }

    override func visit(_ node: FunctionTypeSyntax) -> SyntaxVisitorContinueKind {
        if function == nil { function = node }
        return .skipChildren
    }

    override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
        names.append(node.name)
        return .visitChildren
    }

    override func visit(_ node: MemberTypeSyntax) -> SyntaxVisitorContinueKind {
        names.append(node.name)
        return .visitChildren
    }
}

/// A leading value function shadows an unqualified call with its own signature.
/// Its body is still visited, including any calls to self made from inside it.
private func callsLocalFunction(_ name: String, _ call: FunctionCallExprSyntax) -> Bool {
    guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return false }
    var scope = call.parent
    while let parent = scope, !parent.is(MemberBlockSyntax.self) {
        if let statements = parent.as(CodeBlockItemListSyntax.self) {
            for item in statements {
                guard let function = item.item.as(FunctionDeclSyntax.self) else { break }
                guard function.name.spelling == name else { continue }
                let parameters = function.signature.parameterClause.parameters
                guard function.signature.returnClause != nil, parameters.count == call.arguments.count else { return false }
                return zip(parameters, call.arguments).allSatisfy { parameter, argument in
                    let label = parameter.firstName.spelling
                    return (label == "_" ? nil : label) == argument.label?.spelling
                }
            }
        }
        scope = parent.parent
    }
    return false
}

/// The name of a call on the model itself: `name(...)` or `self.name(...)`. A call on a member, `right.mute()` or
/// `self.right.mute()`, has none.
private func ownCallName(_ call: FunctionCallExprSyntax) -> String? {
    if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) {
        let name = reference.baseName.spelling
        return callsLocalFunction(name, call) ? nil : name
    }
    guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
          let base = member.base?.as(DeclReferenceExprSyntax.self), base.baseName.tokenKind == .keyword(.self) else { return nil }
    return member.declName.baseName.spelling
}

/// Every call on the model itself anywhere in the model: in its methods, its claims and its initializer. A type nested
/// in the model has methods of its own, so a call inside it is not a call on the model.
private final class ModelCalls: SyntaxVisitor {
    let root: StructDeclSyntax
    var calls: [(name: String, node: FunctionCallExprSyntax)] = []

    init(root: StructDeclSyntax) {
        self.root = root
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { node.id == root.id ? .visitChildren : .skipChildren }
    override func visit(_: EnumDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_: ClassDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_: ActorDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let name = ownCallName(node) { calls.append((name, node)) }
        return .visitChildren
    }
}

/// Every call on the model itself, with the node to point at.
private final class OwnCalls: SyntaxVisitor {
    var calls: [(name: String, node: FunctionCallExprSyntax)] = []

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let name = ownCallName(node) { calls.append((name, node)) }
        return .visitChildren
    }
}

/// Every `#anyOf` inside a declaration.
private final class StartingValueWords: SyntaxVisitor {
    var found: [MacroExpansionExprSyntax] = []

    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        if node.macroName.text == "anyOf" { found.append(node) }
        return .visitChildren
    }
}

/// Every token of the model, outside the models nested in it.
private final class ModelTokens: SyntaxVisitor {
    let root: StructDeclSyntax
    let modelNames: Set<String>
    var tokens: [TokenSyntax] = []

    init(root: StructDeclSyntax, modelNames: Set<String>) {
        self.modelNames = modelNames
        self.root = root
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        node.id != root.id && Gate.modelAttribute(in: node, names: modelNames) != nil ? .skipChildren : .visitChildren
    }

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        tokens.append(token)
        return .skipChildren
    }
}

/// The names the model declares: its members, its nested types, parameters and locals. A reference to one of these
/// is the author's own word, even when it is spelled like a hidden input.
private final class DeclaredNames: SyntaxVisitor {
    var names: Set<String> = []

    override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
        names.insert(node.identifier.spelling)
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        names.insert(node.name.spelling)
        return .visitChildren
    }

    override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
        names.insert((node.secondName ?? node.firstName).spelling)
        return .visitChildren
    }

    override func visit(_ node: ClosureShorthandParameterSyntax) -> SyntaxVisitorContinueKind {
        names.insert(node.name.spelling)
        return .visitChildren
    }

    override func visit(_ node: ClosureParameterSyntax) -> SyntaxVisitorContinueKind {
        names.insert((node.secondName ?? node.firstName).spelling)
        return .visitChildren
    }

    override func visit(_ node: EnumCaseElementSyntax) -> SyntaxVisitorContinueKind { insert(node.name) }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { insert(node.name) }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { insert(node.name) }
    override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind { insert(node.name) }
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { insert(node.name) }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind { insert(node.name) }

    private func insert(_ name: TokenSyntax) -> SyntaxVisitorContinueKind {
        names.insert(name.spelling)
        return .visitChildren
    }
}

/// Declaration diagnostics only. A concrete substitution cannot grant
/// Equatable to an unconstrained payload or introduce a missing local name.
private final class PayloadUses: SyntaxVisitor {
    let payloads: Set<String>
    let declared: Set<String>
    var opaque = Set<String>()
    var issues: [(Syntax, String)] = []

    init(payloads: Set<String>, declared: Set<String>) {
        self.payloads = payloads
        self.declared = declared
        super.init(viewMode: .sourceAccurate)
    }

    private func carriesPayload(_ type: TypeSyntax) -> Bool {
        type.tokens(viewMode: .sourceAccurate).contains { payloads.contains($0.spelling) }
    }

    private func carriesPayload(_ value: ExprSyntax) -> Bool {
        if let reference = value.as(DeclReferenceExprSyntax.self) { return opaque.contains(reference.baseName.spelling) }
        if let array = value.as(ArrayExprSyntax.self) { return array.elements.contains { carriesPayload($0.expression) } }
        if let element = value.as(SubscriptCallExprSyntax.self) { return carriesPayload(element.calledExpression) }
        if let member = value.as(MemberAccessExprSyntax.self),
           member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" {
            return opaque.contains(member.declName.baseName.spelling)
        }
        return false
    }

    override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
        let name = (node.secondName ?? node.firstName).spelling
        if carriesPayload(node.type) { opaque.insert(name) } else { opaque.remove(name) }
        return .skipChildren
    }

    override func visitPost(_ node: PatternBindingSyntax) {
        guard let id = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.spelling else { return }
        if node.typeAnnotation.map({ carriesPayload($0.type) }) == true ||
            node.initializer.map({ carriesPayload($0.value) }) == true {
            opaque.insert(id)
        } else { opaque.remove(id) }
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.is(AssignmentExprSyntax.self), let read = node.rightOperand.as(DeclReferenceExprSyntax.self),
           read.baseName.text != "self", !declared.contains(read.baseName.spelling) {
            issues.append((Syntax(read), "`\(read.baseName.spelling)` is not a property, parameter or `let` of this model."))
        }
        if let operation = node.operator.as(BinaryOperatorExprSyntax.self),
           ["==", "!="].contains(operation.operator.text), !node.leftOperand.is(NilLiteralExprSyntax.self),
           !node.rightOperand.is(NilLiteralExprSyntax.self), carriesPayload(node.leftOperand) || carriesPayload(node.rightOperand) {
            issues.append((Syntax(operation), "A Sendable payload does not promise equality. Compare a declared property instead."))
        }
        return .visitChildren
    }
}

/// References to a hidden input anywhere in the model: a call or member access through one of the listed names.
private final class HiddenInputReferences: SyntaxVisitor {
    let root: StructDeclSyntax
    let modelNames: Set<String>
    let declared: Set<String>
    var found: [DeclReferenceExprSyntax] = []

    init(root: StructDeclSyntax, declared: Set<String>, modelNames: Set<String>) {
        self.modelNames = modelNames
        self.root = root
        self.declared = declared
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        node.id != root.id && Gate.modelAttribute(in: node, names: modelNames) != nil ? .skipChildren : .visitChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.spelling
        if name == "MemberID", !declared.contains(name) {
            found.append(node)
            return .skipChildren
        }
        guard Gate.hiddenInputs.contains(name) else { return .skipChildren }
        if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id {
            // `value.name(...)`: a method of another value.
            guard let call = member.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == member.id else {
                return .skipChildren
            }
            let module = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text
            if module == "self", declared.contains(name) { return .skipChildren }
            found.append(node)
            return .skipChildren
        }
        // A bare name: `Date()`, `Date.now`, `print(x)`. The author's own declarations of the same name are allowed.
        guard !declared.contains(name) else { return .skipChildren }
        found.append(node)
        return .skipChildren
    }
}

/// `for ... in` over a stored Set or Dictionary of the model, read as it is, not sorted first.
private final class UnorderedLoops: SyntaxVisitor {
    let properties: Set<String>
    var found: [(sequence: ExprSyntax, name: String)] = []

    init(properties: Set<String>) {
        self.properties = properties
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        if let name = propertyName(node.sequence) { found.append((node.sequence, name)) }
        return .visitChildren
    }

    /// `name`, `self.name`, `name.keys`, `name.values`, and the same through `self`.
    private func propertyName(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            let name = reference.baseName.spelling
            return properties.contains(name) ? name : nil
        }
        guard let member = expression.as(MemberAccessExprSyntax.self), let base = member.base else { return nil }
        let name = member.declName.baseName.spelling
        if base.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
            return properties.contains(name) ? name : nil
        }
        guard ["keys", "values"].contains(name) else { return nil }
        return propertyName(base)
    }
}
