import SwiftDiagnostics
import SwiftOperators
import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLACompilerStack

extension ModelReader {
    /// Preserve the concrete declaration result for both engine expansion and bound receivers.
    func declarationResult(
        header: Gate.ModelHeader, result: Read?, receivers: [SyntaxIdentifier: String],
        definite: [SwiftDiagnostics.Diagnostic] = [], unresolved: [SwiftDiagnostics.Diagnostic] = []
    ) -> Gate.DeclarationResult {
        var checked = Gate.DeclarationResult(header: header, model: result?.model, claimIndices: result?.claimIndices ?? [:],
            processes: resolvedProcesses, receivers: receivers, procedureNames: procedureNames,
            stepResults: stepResults, implicitSteps: implicitSteps, linkedCalls: linkedCalls,
            diagnostics: definite, unresolved: unresolved, bodyErrors: definite)
        if let result {
            checked.bindSites(of: result.member, local: resolvedSites)
            checked.effects = result.effects
            checked.inputCommitments = Gate.inputCommitments(result.model)
        }
        checked.libraryBodies = libraryBodies
        checked.serviceSteps = serviceSteps
        return checked
    }
}

extension Gate {
    /// The closed owner includes synchronous calls and the handlers they trigger.
    /// A stored assertion can fail after Swift has returned. Keep the whole attempt
    /// private whenever the selected operation could produce one.
    static func inputCommitments(_ model: Model) -> [(name: String, inPlace: Bool)] {
        func local(_ field: Model.Field.Storage) -> Bool {
            switch field {
            case .linked, .queue: false
            case .owned(let parts): parts.allSatisfy(local)
            case .state, .position, .carried, .effects: true
            }
        }
        let closed = model.pools.isEmpty && model.fields.allSatisfy { local($0.storage) }
        let authored = authoredSteps(of: model)
        let turns = Set(model.processes.flatMap(\.steps))
        var order: [String] = []
        var safe: [String: Bool] = [:]
        for index in model.actions.indices where !turns.contains(index) {
            let action = model.actions[index]
            let name = action.name.unescapedSwift
            if safe[name] == nil { order.append(name) }
            safe[name] = (safe[name] ?? closed)
                && action.body.allSatisfy { $0.assertionSites.isEmpty }
                && StmtReader.firstRequest(in: action.body) == nil
                && !StmtReader.picks(action.body)
                && StmtReader.canRunInPlace(authored(action.body))
        }
        return order.map { ($0, safe[$0] == true) }
    }

    private static func authoredSteps(of model: Model) -> ([Stmt]) -> [Stmt] {
        // A model with outputs starts each step by emptying the step's requests. That slot is the machine's, not
        // the author's struct's, so a refusal after it still leaves the struct unchanged.
        let requests = Set(model.fields.indices.filter { model.fields[$0].storage == .effects }.map(FieldID.init))
        func authored(_ body: [Stmt]) -> [Stmt] {
            guard case .assign(let field, _, _)? = body.first, requests.contains(field) else { return body }
            return Array(body.dropFirst())
        }
        return authored
    }

    /// The process and site ordinals are local to the defining role. The action
    /// index addresses the checked body, including calls and synchronous handlers.
    package struct OwnerSite: Sendable {
        package let path: [Int]
        package let process: Int
        package let ordinal: Int
        package let action: Int
    }

    /// The checked step spelling is used only for source selection and for
    /// emitting a Swift case. The site and path uniquely identify the operation.
    package struct EnabledSite: Sendable {
        package let name: String
        package let site: OwnerSite
        package let handles: [String]
        package let ownBox: Bool

        package var qualified: String { (handles + [name]).joined(separator: ".") }
    }

    /// Only a resolved owner carries operation addresses. A detached storage
    /// signature cannot supply an executable site.
    package struct DeclarationResult: Sendable {
        fileprivate var inputs: Range<Int>?
        package fileprivate(set) var sites: [OwnerSite] = []
        package fileprivate(set) var enabledSites: [EnabledSite] = []

        mutating func bindSites(of member: Member, local: [OwnerSite]) {
            inputs = 0..<member.authored
            sites = local
            enabledSites = member.enabledSites
            queriedSites = member.queriedSites
        }

        /// The owner presentation excludes a method that reads an owned site,
        /// just as it excludes a method that reads the corresponding member.
        package var heldQueryUsers: Set<String> {
            guard let body = resolvedOwner ?? model else { return [] }
            let carried = Set(queriedSites.filter { !$0.site.path.isEmpty }.map { $0.site.action })
            guard !carried.isEmpty else { return [] }
            let inputs = authoredInputs ?? []
            let helpers = body.helpers.filter { !$0.value.queriedActions.isDisjoint(with: carried) }
            let operations = (inputs + turnActions.map { body.actions[$0] }).filter {
                !$0.queriedActions.isDisjoint(with: carried)
            }
            return Set(operations.map { $0.name.unescapedSwift } + helpers.map { $0.name.unescapedSwift })
        }

        package fileprivate(set) var queriedSites: [EnabledSite] = []

        /// Preserve the process reader's order, even when two sites use one method.
        package var turnActions: [Int] { sites.map(\.action) }

        /// Only declared inputs belong to the owner. Appended child operations
        /// keep their own domains and do not supply a public overload here.
        package var authoredInputs: [Model.Action]? {
            guard let body = resolvedOwner ?? model, let inputs else { return nil }
            return inputs.map { body.actions[$0] }
        }
        package let header: ModelHeader?
        package let model: Model?
        package var inputCommitments: [(name: String, inPlace: Bool)] = []
        package var effects: OperationEffects?
        /// Methods selected by the same library read that checked the model, including transitive calls.
        package var libraryBodies: [String: String] = [:]
        /// The model read with calls on types from other files as placeholders (`ExprReader.opaqueTypeCalls`), when
        /// `model` could not be read for that reason alone. Only the shape of its steps is used: `inPlaceSteps` and
        /// `stillSteps`. The module gate, which sees every file, checks the real model.
        fileprivate var shapeModel: Model?
        /// Storage compatibility alone is safe to retain for an awaiting
        /// continuation. It supplies neither an action body nor a write proof.
        fileprivate var attachedStorageFits = false
        /// A local storage surface keeps the checked owner's operation and field IDs.
        /// Its own storage ordinals belong only to the generated layout.
        package private(set) var resolvedOwner: Model?

        /// A method without a resolved body must keep the machine's rollback copy.
        /// If a method is reached in several contexts, all of them must be safe.
        package var inPlaceSteps: Set<String> {
            stepsInPlace(picking: false)
        }

        /// Methods that make a choice (`#oneOf`) and otherwise run in place: every choice and every refusal comes before
        /// the first write. A running model takes one in place and, when a run is refused, tries the next value, since
        /// the refused run wrote nothing (`_pickInPlace`).
        package var pickingSteps: Set<String> { stepsInPlace(picking: true) }

        /// Any input may be called synchronously by a holder. Unlike pickingSteps,
        /// this must include bodies whose writes need isolation on refusal.
        package var choosingInputs: Set<String>? {
            guard let checked = model ?? resolvedOwner ?? shapeModel else { return nil }
            let turns = Set(processes.flatMap(\.steps))
            return Set(checked.actions.indices.compactMap { index in
                let action = checked.actions[index]
                return !turns.contains(index) && StmtReader.picks(action.body) ? action.name.unescapedSwift : nil
            })
        }

        /// The methods whose every action runs in place: with `picking`, those of them that make a choice; without, those
        /// that make none.
        private func stepsInPlace(picking: Bool) -> Set<String> {
            guard let model = model ?? resolvedOwner ?? shapeModel else { return [] }
            let methods = Dictionary(grouping: model.actions, by: { $0.name.unescapedSwift })
            let authored = Gate.authoredSteps(of: model)
            return Set(methods.compactMap { name, actions in
                actions.contains { StmtReader.picks($0.body) } == picking
                    && actions.allSatisfy { action in
                        let body = authored(action.body)
                        return StmtReader.canRunInPlace(body, allowingPicks: picking, strict: self.model == nil && resolvedOwner == nil)
                    } ? name : nil
            })
        }

        /// Methods that change no field and say nothing: every write in their bodies is to where the process stands, or
        /// the step's own emptying of its requests. A turn of such a method that leaves the process where it stood is a
        /// stutter, no step: it changes nothing a check can see.
        package var stillSteps: Set<String> {
            guard let model = model ?? resolvedOwner ?? shapeModel else { return [] }
            let methods = Dictionary(grouping: model.actions, by: { $0.name.unescapedSwift })
            let requests = Set(model.fields.indices.filter { model.fields[$0].storage == .effects }.map(FieldID.init))
            let positions = Set(model.fields.indices.filter { model.fields[$0].storage == .position }.map(FieldID.init))
            func still(_ body: [Stmt]) -> Bool {
                body.allSatisfy { statement in
                    switch statement {
                    case .assign(let field, _, _): positions.contains(field)
                    // A request to a service acts outside the model, so a step that makes one is a step.
                    case .send, .request: false
                    case .branch(_, let then, let otherwise, _): still(then) && still(otherwise)
                    case .when, .assertion, .local, .pick: true
                    }
                }
            }
            func authored(_ body: [Stmt]) -> [Stmt] {
                guard case .assign(let field, _, _)? = body.first, requests.contains(field) else { return body }
                return Array(body.dropFirst())
            }
            return Set(methods.compactMap { name, actions in actions.allSatisfy { still(authored($0.body)) } ? name : nil })
        }

        /// For each method that sends nothing and writes only the author's own stored fields and its outputs, the names of
        /// the fields it may write. A turn of one that leaves its process where it stood is a stutter exactly when those
        /// fields keep their values and it said nothing, so a run that takes it in place compares them and counts what it
        /// said (`stillSteps` need no comparison).
        package var writtenFields: [String: Set<String>] {
            guard let model = model ?? resolvedOwner else { return [:] }
            let methods = Dictionary(grouping: model.actions, by: { $0.name.unescapedSwift })
            let requests = Set(model.fields.indices.filter { model.fields[$0].storage == .effects }.map(FieldID.init))
            func writes(_ body: [Stmt]) -> Set<FieldID>? {
                var fields: Set<FieldID> = []
                for statement in body {
                    switch statement {
                    case .assign(let field, _, _): fields.insert(field)
                    case .send: return nil
                    case .branch(_, let then, let otherwise, _):
                        guard let one = writes(then), let other = writes(otherwise) else { return nil }
                        fields.formUnion(one.union(other))
                    case .when, .assertion, .local, .pick, .request: break
                    }
                }
                return fields
            }
            func authored(_ body: [Stmt]) -> [Stmt] {
                guard case .assign(let field, _, _)? = body.first, requests.contains(field) else { return body }
                return Array(body.dropFirst())
            }
            return methods.reduce(into: [:]) { written, method in
                var names: Set<String> = []
                for action in method.value {
                    guard let fields = writes(authored(action.body)) else { return }
                    for field in fields where model.fields[field.index].storage != .position
                        && model.fields[field.index].storage != .effects {
                        guard model.fields[field.index].storage == .state else { return }
                        names.insert(model.fields[field.index].name.unescapedSwift)
                    }
                }
                written[method.key] = names
            }
        }

        /// Authored member ordinal to checked claim index, including any preceding member claims.
        package let claimIndices: [Int: Int]
        /// The model's own processes in reading order.
        package var processes: [Model.Process]
        /// Direct calls for Swift signatures, including when a sibling type is not in scope.
        package let receivers: [SyntaxIdentifier: String]
        package var witnessServices: Set<String> { Set(receivers.values) }
        package let procedureNames: Set<String>
        /// Header spellings for the async twins, even when a step body refers to a sibling.
        package let stepResults: [String: StepResult]
        package let implicitSteps: [String: FunctionDeclSyntax]
        /// The steps written for service calls, as the machine runs them: they ask the app's gateway on an actor.
        package var serviceSteps: [String: FunctionDeclSyntax] = [:]
        package let linkedCalls: [String: LinkedAwaitSyntax]
        package let diagnostics: [SwiftDiagnostics.Diagnostic]
        /// Why the body could not be resolved in isolation. The module reader has all the
        /// declarations needed to distinguish a missing name from one in a different file.
        package let unresolved: [SwiftDiagnostics.Diagnostic]
        /// Body errors that stop the source driver too, even when it leaves the authoring rules to the macro.
        package var bodyErrors: [SwiftDiagnostics.Diagnostic] = []

        /// Rebind the native field layout to the checked owner. Removed members shift property
        /// ordinals and a generated return in a placeholder step can shift subsequent method keys.
        /// The original action domains, process plans and facts about writes stay on the owner.
        package func nativeSurface(
            of declaration: StructDeclSyntax, keeping ordinals: [Int], in view: StructDeclSyntax
        ) throws(HeaderError) -> Self {
            guard let header, let model else {
                throw HeaderError(message: "Resolve the holder with its members before generating its storage.", source: declaration.name)
            }
            let original = Array(declaration.memberBlock.members)
            guard ordinals.count == view.memberBlock.members.count else {
                throw HeaderError(message: "The holder's storage layout lost its declaration map.", source: declaration.name)
            }
            var inputs = header.inputs
            inputs.actions = [:]
            inputs.otherParameters = [:]
            var checks: [Int: CheckingDeclaration] = [:]
            var indices: [Int: Int] = [:]
            var refinements: [Int: RefinementDeclaration] = [:]
            for (index, pair) in zip(ordinals, view.memberBlock.members).enumerated() {
                let (ordinal, item) = pair
                checks[index] = header.checks[ordinal]
                indices[index] = claimIndices[ordinal]
                refinements[index] = header.refinements[ordinal]
                guard let projected = item.decl.as(FunctionDeclSyntax.self),
                      let method = original[ordinal].decl.as(FunctionDeclSyntax.self) else { continue }
                let source = Inputs.key(method, in: declaration)
                let target = Inputs.key(projected, in: view)
                inputs.actions[target] = header.inputs.actions[source]
                inputs.otherParameters[target] = header.inputs.otherParameters[source]
            }
            let signature = ModelHeader(name: header.name, output: header.output, processes: header.processes,
                initializer: nil, checks: checks, refinements: refinements, members: .init(), inputs: inputs,
                nextFairness: header.nextFairness, parameters: header.parameters)
            var result = Self(header: signature, model: nil, claimIndices: indices, processes: processes, receivers: receivers,
                procedureNames: procedureNames, stepResults: stepResults, implicitSteps: implicitSteps, linkedCalls: linkedCalls,
                diagnostics: diagnostics, unresolved: unresolved, bodyErrors: bodyErrors)
            result.resolvedOwner = model
            result.sites = sites
            result.enabledSites = enabledSites.filter { $0.site.path.isEmpty }
            result.queriedSites = queriedSites.filter { $0.site.path.isEmpty }
            result.inputs = self.inputs
            result.libraryBodies = libraryBodies
            result.serviceSteps = serviceSteps
            return result
        }

        /// A detached expansion can have resolved the caller's continuation even when
        /// Swift hides a sibling. Keep that signature without importing a proof of
        /// stuttering or rollback safety from an empty method body.
        package func attachedTurns(in storage: Self, memberSteps: [String]) -> Self {
            guard storage.header != nil, header?.processes.isEmpty == false else { return storage }
            var result = Self(header: storage.header, model: nil, claimIndices: storage.claimIndices,
                processes: processes, receivers: receivers, procedureNames: procedureNames, stepResults: stepResults,
                implicitSteps: implicitSteps, linkedCalls: linkedCalls, diagnostics: diagnostics,
                unresolved: unresolved, bodyErrors: bodyErrors)
            result.serviceSteps = serviceSteps
            result.libraryBodies = libraryBodies
            for index in result.processes.indices {
                guard var plan = result.processes[index].plan else { continue }
                for turn in plan.turns.indices where memberSteps.contains(plan.turns[turn].name) {
                    plan.turns[turn].asksEnabledness = false
                }
                result.processes[index].plan = plan
            }
            return result
        }
    }

    /// The source of linked records, enums and authored libraries, set by the model macro for its expansion. Without them a
    /// model whose fields, inputs or outputs carry a shared record could not be read here: it would get no in-place
    /// steps and escape the checks-before-writes rule.
    @TaskLocal package static var linkedShared: [String] = []

    /// Engine clients share the same target trees instead of parsing each linked text in each role.
    @TaskLocal package static var targetLinks: [DeclSyntax]?

    package static func foldedLink(_ syntax: DeclSyntax) -> DeclSyntax {
        OperatorTable.standardOperators.foldAll(syntax) { _ in }.as(DeclSyntax.self) ?? syntax
    }

    private static func declarations() -> [DeclSyntax] {
        targetLinks ?? linkedShared.compactMap { text in
            let file = parse(text)
            let folded = OperatorTable.standardOperators.foldAll(file) { _ in }.as(SourceFileSyntax.self) ?? file
            return folded.statements.first?.item.as(DeclSyntax.self)
        }
    }

    /// Keep the original syntax for Fix-Its. Only the expression reader needs folded operators.
    package static func check(declaration: StructDeclSyntax, nestedInModel: Bool = false) -> DeclarationResult {
        // The compiler stack runs on its own thread, which does not inherit task-local values.
        let shared = declarations()
        return CompilerStack.run {
            read(declaration: declaration, nestedInModel: nestedInModel, sharedSources: shared)
        }
    }

    /// The attached storage view receives only the signatures of links that its
    /// process awaits. The holder checks settings, constructors and actual services.
    package static func check(ownPart declaration: StructDeclSyntax, awaiting links: [String: TypeSyntax]) -> DeclarationResult {
        let shared = declarations()
        return CompilerStack.run {
            read(declaration: declaration, nestedInModel: false, attachedLinks: links, sharedSources: shared)
        }
    }

    private static func read(
        declaration: StructDeclSyntax, nestedInModel: Bool, attachedLinks: [String: TypeSyntax] = [:],
        sharedSources declarations: [DeclSyntax]
    ) -> DeclarationResult {
        let header: ModelHeader
        do { header = try modelHeader(declaration) } catch {
            let issue = SwiftDiagnostics.Diagnostic(node: error.source, message: error)
            return .init(header: nil, model: nil, claimIndices: [:], processes: [],
                receivers: [:], procedureNames: [], stepResults: [:], implicitSteps: [:], linkedCalls: [:],
                diagnostics: [issue], unresolved: [])
        }
        let (issues, _, receivers) = authoring(in: declaration, nestedInModel: nestedInModel, parameters: header.parameters)
        guard issues.isEmpty else {
            return .init(header: header, model: nil, claimIndices: [:], processes: [],
                receivers: receivers, procedureNames: [], stepResults: [:], implicitSteps: [:], linkedCalls: [:],
                diagnostics: issues, unresolved: [])
        }
        // Swift type-checks open declarations in the defining module. Only the
        // consuming alias can supply a checked field layout and operation bodies.
        if header.parameters.isTemplate {
            return .init(header: header, model: nil, claimIndices: [:], processes: [],
                receivers: receivers, procedureNames: [], stepResults: [:], implicitSteps: [:], linkedCalls: [:],
                diagnostics: [], unresolved: [])
        }
        let source = declaration.detached
        let folded = OperatorTable.standardOperators.foldAll(source) { _ in }.as(StructDeclSyntax.self) ?? source
        // Use the module reader's helper resolution. A library enum supplies functions,
        // never a value type. A partial read still cannot justify a write set.
        let libraries = declarations.compactMap { $0.as(EnumDeclSyntax.self) }.filter { $0.attributes.has(Vocabulary.library) }
        let shared = declarations.filter { $0.as(EnumDeclSyntax.self)?.attributes.has(Vocabulary.library) != true }
        var reader = ModelReader(file: declaration.name.text, shared: libraries)
        reader.declarationOnly = true
        reader.attachedLinks = attachedLinks
        if !shared.isEmpty, let types = SharedTypes(module: "SwiftTLALinked", declarations: shared) { reader.imports = [types] }
        let result = readNested(folded, header: header, into: &reader)
        let unresolved = reader.refusals.map { refusal in diagnostic(refusal, in: declaration) }
        // A step body is not lowered, so nothing after the macro reads its names. A field whose type a sibling declares
        // may be out of scope here, so a name the model declares stays unresolved.
        let definite = zip(reader.refusals, unresolved).filter { refusal, issue in
            switch refusal.evidence {
            case .unresolved: false
            case .missingName: inStep(issue.node) && !declaresMember(issue.node.trimmedDescription, in: declaration)
            case .writeOrder: true
            }
        }.map(\.1)
        var checked = reader.declarationResult(header: header, result: attachedLinks.isEmpty ? result : nil,
            receivers: receivers, definite: definite, unresolved: unresolved)
        if !attachedLinks.isEmpty, let result {
            checked.attachedStorageFits = checked.canStoreFields(of: result.model)
        }
        // A name only another file declares stops the read here, though the steps' shape is plain. Read that shape.
        if attachedLinks.isEmpty, result?.model == nil, !reader.refusals.isEmpty, reader.refusals.allSatisfy({ $0.evidence == .unresolved }) {
            var shape = ModelReader(file: declaration.name.text, shared: libraries)
            shape.declarationOnly = true
            shape.imports = reader.imports
            shape.opaqueTypeCalls = true
            if let read = readNested(folded, header: header, into: &shape), shape.refusals.isEmpty { checked.shapeModel = read.model }
        }
        return checked
    }

    private static func inStep(_ node: Syntax) -> Bool {
        var parent = node.parent
        while let current = parent {
            if let function = current.as(FunctionDeclSyntax.self) { return function.attributes.has(Vocabulary.step) }
            parent = current.parent
        }
        return false
    }

    /// `$name` is the projection of the member `name`.
    private static func declaresMember(_ written: String, in declaration: StructDeclSyntax) -> Bool {
        let name = written.hasPrefix("$") ? String(written.dropFirst()) : written
        return declaration.memberBlock.members.contains { member in
            let decl = member.decl
            if let variable = decl.as(VariableDeclSyntax.self) {
                return variable.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name }
            }
            return decl.as(FunctionDeclSyntax.self)?.name.text == name
                || decl.asProtocol(NamedDeclSyntax.self)?.name.text == name
        }
    }

    private static func diagnostic(_ refusal: Refusal, in declaration: StructDeclSyntax) -> SwiftDiagnostics.Diagnostic {
        let start = declaration.position.utf8Offset + refusal.span.utf8.lowerBound
        let position = AbsolutePosition(utf8Offset: start)
        // The token may be just the base of a subscript or call. Retain
        // the entire offending expression when it exists in the source.
        let end = start + refusal.span.utf8.count
        let token = declaration.token(at: position).map(Syntax.init) ?? Syntax(declaration)
        var node = token
        while node.endPositionBeforeTrailingTrivia.utf8Offset < end, let parent = node.parent,
              parent.positionAfterSkippingLeadingTrivia == position,
              parent.endPositionBeforeTrailingTrivia.utf8Offset <= end {
            node = parent
        }
        // A labeled attribute argument starts with its label. Only an
        // expression should grow the highlight beyond the first token.
        if !node.is(ExprSyntax.self) { node = token }
        return SwiftDiagnostics.Diagnostic(node: node, position: position, message: BodyIssue(message: refusal.message))
    }

    /// The macro sees nested model declarations even when siblings in the
    /// enclosing file are unavailable. Read the actual roles before their owner.
    private static func readNested(
        _ model: StructDeclSyntax, header: ModelHeader, into reader: inout ModelReader
    ) -> ModelReader.Read? {
        for member in model.memberBlock.members {
            guard let nested = member.decl.as(StructDeclSyntax.self), modelAttribute(in: nested, names: builtInModels) != nil,
                  let header = try? modelHeader(nested) else { continue }
            var child = ModelReader(file: reader.file, shared: reader.shared)
            child.declarationOnly = reader.declarationOnly
            child.imports = reader.imports
            child.opaqueTypeCalls = reader.opaqueTypeCalls
            guard let result = readNested(nested, header: header, into: &child) else { continue }
            reader.members[nested.name.text] = result.member
            reader.targets[nested.name.text] = result.model
        }
        return reader.read(model, header: header)
    }

    private struct BodyIssue: DiagnosticMessage {
        let message: String
        var diagnosticID: MessageID { MessageID(domain: "SwiftTLA", id: "model-body") }
        var severity: DiagnosticSeverity { .error }
    }
}

extension Gate.DeclarationResult {
    /// Whether the model's machine loads from the author's struct alone (`SwiftEmitter.heldStored`), so that the one
    /// runtime can take its steps on the struct: the struct's fields, the position of at most one process, each place
    /// the process stands at one case of its `Position`, the requests of the last step, and the values the process
    /// keeps between its turns: its locals, procedure slots, stack and waiting flag (`SwiftEmitter.keptFields`).
    /// Forwarded results and process families still require other storage.
    package var loadsFromStruct: Bool {
        if let model { return canStoreFields(of: model) }
        return attachedStorageFits
    }

    fileprivate func canStoreFields(of formal: Model) -> Bool {
        guard diagnostics.isEmpty,
              formal.fields.allSatisfy({ field in
                  switch field.storage {
                  case .state, .position, .carried, .effects: true
                  case .queue, .linked, .owned: header?.isSystem == true
                  }
              }) else { return false }
        let carried = Set(formal.fields.indices.filter { formal.fields[$0].storage == .carried })
        if !carried.isEmpty {
            let plans = processes.compactMap(\.plan)
            guard plans.count == processes.count,
                  plans.allSatisfy({ plan in plan.locals.allSatisfy {
                      $0.start != nil || $0.storedAsArray || formal.fields[$0.field.index].type.isOptional
                  } }),
                  Set(plans.flatMap { $0.locals.map(\.field.index) + ($0.waiting.map { [$0.index] } ?? []) }) == carried
            else { return false }
        }
        return processes.allSatisfy { process in
            let names = process.steps.map { formal.actions[$0].name }.map { $0.tla ?? $0.unescapedSwift } + ["finished"]
            return Set(names).count == names.count
        }
    }
}
