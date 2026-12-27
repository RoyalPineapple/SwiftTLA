import SwiftDiagnostics
import SwiftOperators
import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLACompilerStack

extension Gate {
    /// An attached macro receives one declaration. Swift does not supply the declarations of
    /// adjacent types, sibling models, output enums or imported libraries to that callback.
    package struct DeclarationResult: Sendable {
        package let header: ModelHeader?
        package let model: Model?
        /// Methods selected by the same library read that checked the model, including transitive calls.
        package var libraryBodies: [String: String] = [:]
        /// The model read with calls on types from other files as placeholders (`ExprReader.opaqueTypeCalls`), when
        /// `model` could not be read for that reason alone. Only the shape of its steps is used: `inPlaceSteps` and
        /// `stillSteps`. The module gate, which sees every file, checks the real model.
        fileprivate var shapeModel: Model?
        /// `shapeModel` is a whole read, with no placeholder: an own part's view (`forOwnPart`). Its writes are exact.
        fileprivate var shapeIsWhole = false
        /// The most each step sends on each link, when the read judged the model (`ModelReader.Read.mostSends`).
        package var mostSends: [String: [String: Int]] = [:]

        /// A method without a resolved body must keep the machine's rollback copy.
        /// If a method is reached in several contexts, all of them must be safe.
        package var inPlaceSteps: Set<String> {
            if let ownPartSteps { return ownPartSteps.inPlace }
            return stepsInPlace(picking: false)
        }

        /// Methods that make a choice (`#oneOf`) and otherwise run in place: every choice and every refusal comes before
        /// the first write. A running model takes one in place and, when a run is refused, tries the next value, since
        /// the refused run wrote nothing (`_pickInPlace`).
        package var pickingSteps: Set<String> { stepsInPlace(picking: true) }

        /// Any input may be called synchronously by a holder. Unlike pickingSteps,
        /// this must include bodies whose writes need isolation on refusal.
        package var choosingInputs: Set<String>? {
            guard let checked = model ?? shapeModel else { return nil }
            let turns = Set(processes.flatMap(\.steps))
            return Set(checked.actions.indices.compactMap { index in
                let action = checked.actions[index]
                return !turns.contains(index) && StmtReader.picks(action.body) ? action.name.unescapedSwift : nil
            })
        }

        /// The methods whose every action runs in place: with `picking`, those of them that make a choice; without, those
        /// that make none.
        private func stepsInPlace(picking: Bool) -> Set<String> {
            guard let model = model ?? shapeModel else { return [] }
            let methods = Dictionary(grouping: model.actions, by: { $0.name.unescapedSwift })
            // A model with outputs starts each step by emptying the step's requests. That slot is the machine's, not
            // the author's struct's, so a refusal after it still leaves the struct unchanged.
            let requests = Set(model.fields.indices.filter { model.fields[$0].storage == .effects }.map(FieldID.init))
            func authored(_ body: [Stmt]) -> [Stmt] {
                guard case .assign(let field, _, _)? = body.first, requests.contains(field) else { return body }
                return Array(body.dropFirst())
            }
            // A step in place answers `isEnabled` from the struct itself, which holds the state the step started from
            // only until the step's first write.
            let queries = Model.helperQueries(model.helpers)
            func asks(_ expression: Expr) -> Bool {
                !expression.queriedActions.isEmpty
                    || expression.calledHelpers.contains { queries.indices.contains($0) && !queries[$0].isEmpty }
            }
            func asksBeforeWriting(_ body: [Stmt], _ written: inout Bool) -> Bool {
                for statement in body {
                    guard case .branch(let test, let then, let otherwise, _) = statement else {
                        if written, statement.expressions.contains(where: asks) { return false }
                        switch statement {
                        case .assign, .send, .request: written = true
                        case .when, .assertion, .local, .pick, .branch: break
                        }
                        continue
                    }
                    if written, asks(test) { return false }
                    var inThen = written
                    var inElse = written
                    guard asksBeforeWriting(then, &inThen), asksBeforeWriting(otherwise, &inElse) else { return false }
                    written = inThen || inElse
                }
                return true
            }
            return Set(methods.compactMap { name, actions in
                actions.contains { StmtReader.picks($0.body) } == picking
                    && actions.allSatisfy { action in
                        var written = false
                        let body = authored(action.body)
                        return StmtReader.canRunInPlace(body, allowingPicks: picking, strict: self.model == nil)
                            && asksBeforeWriting(body, &written)
                    } ? name : nil
            })
        }

        /// Methods that change no field and say nothing: every write in their bodies is to where the process stands, or
        /// the step's own emptying of its requests. A turn of such a method that leaves the process where it stood is a
        /// stutter, no step: it changes nothing a check can see.
        package var stillSteps: Set<String> {
            if let ownPartSteps { return ownPartSteps.still }
            guard let model = model ?? shapeModel else { return [] }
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

        /// The own part of a model with members takes the steps of its process from the whole model, which reads them
        /// with their member calls: a step that calls a member runs in place on the whole struct, as the whole model's
        /// reading says (`forOwnPart`).
        package var ownPartSteps: (inPlace: Set<String>, still: Set<String>)?
        /// For each method that sends nothing and writes only the author's own stored fields and its outputs, the names of
        /// the fields it may write. A turn of one that leaves its process where it stood is a stutter exactly when those
        /// fields keep their values and it said nothing, so a run that takes it in place compares them and counts what it
        /// said (`stillSteps` need no comparison).
        package var writtenFields: [String: Set<String>] {
            guard let model = model ?? (shapeIsWhole ? shapeModel : nil) else { return [:] }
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
        /// Names a step body reads that no file can supply. They are among `diagnostics` too; the source driver,
        /// which leaves the authoring rules to the macro, stops at these.
        package var undeclared: [SwiftDiagnostics.Diagnostic] = []

        /// The own view omits member declarations and system claims. Preserve the
        /// process resolved against the complete host, but use the view's own
        /// declaration ordinals and storage layout.
        package func forOwnPart(_ view: StructDeclSyntax, memberSteps: [String] = []) throws(HeaderError) -> Self? {
            guard header?.processes.isEmpty == false else { return nil }
            var own = Self(header: try Gate.modelHeader(view), model: nil, claimIndices: [:], processes: processes, receivers: receivers,
                procedureNames: procedureNames,
                stepResults: stepResults, implicitSteps: implicitSteps, linkedCalls: linkedCalls,
                diagnostics: diagnostics, unresolved: unresolved, undeclared: undeclared)
            own.serviceSteps = serviceSteps
            // The whole model is often not read alone (its members' types are in other files), so the view's reading
            // says which steps run in place. A step that calls a member is empty in the view: it runs in place on the
            // whole struct, and it is still only where the whole model's reading says so.
            let reading = Gate.check(declaration: view)
            let blanked = Set(memberSteps)
            // The whole model's reading leaves a step that calls a member unresolved, so it takes the step to ask whether
            // an action is enabled. Such a step cannot (`WiredSystemSyntax`, which refuses `isEnabled` beside it).
            for process in own.processes.indices {
                guard var plan = own.processes[process].plan else { continue }
                for turn in plan.turns.indices where blanked.contains(plan.turns[turn].name) {
                    plan.turns[turn].asksEnabledness = false
                }
                own.processes[process].plan = plan
            }
            own.ownPartSteps = (inPlaceSteps.union(reading.inPlaceSteps),
                                stillSteps.union(reading.stillSteps.subtracting(blanked)))
            own.shapeModel = reading.model ?? reading.shapeModel
            own.shapeIsWhole = reading.model != nil
            return own
        }
    }

    /// The source of linked records, enums and authored libraries, set by the model macro for its expansion. Without them a
    /// model whose fields, inputs or outputs carry a shared record could not be read here: it would get no in-place
    /// steps and escape the checks-before-writes rule.
    @TaskLocal package static var linkedShared: [String] = []

    /// Keep the original syntax for Fix-Its. Only the expression reader needs folded operators.
    package static func check(declaration: StructDeclSyntax, nestedInModel: Bool = false) -> DeclarationResult {
        // The compiler stack runs on its own thread, which does not inherit task-local values.
        let shared = linkedShared
        return CompilerStack.run {
            read(declaration: declaration, nestedInModel: nestedInModel, linksGiven: false, sharedSources: shared)
        }
    }

    /// `check(declaration:)` of a model's own part that keeps the links its holder gives it and its process awaits:
    /// the linked models' declarations are out of sight, so the gate takes the links as given (its holder checks them).
    package static func check(ownPartAwaitingGivenLinks declaration: StructDeclSyntax) -> DeclarationResult {
        let shared = linkedShared
        return CompilerStack.run { read(declaration: declaration, nestedInModel: false, linksGiven: true, sharedSources: shared) }
    }

    private static func read(
        declaration: StructDeclSyntax, nestedInModel: Bool, linksGiven: Bool, sharedSources: [String]
    ) -> DeclarationResult {
        let header: ModelHeader
        do { header = try modelHeader(declaration) } catch {
            let issue = SwiftDiagnostics.Diagnostic(node: error.source, message: error)
            return .init(header: nil, model: nil, claimIndices: [:], processes: [],
                receivers: [:], procedureNames: [], stepResults: [:], implicitSteps: [:], linkedCalls: [:],
                diagnostics: [issue], unresolved: [])
        }
        let (issues, _, receivers) = authoring(in: declaration, nestedInModel: nestedInModel)
        guard issues.isEmpty else {
            return .init(header: header, model: nil, claimIndices: [:], processes: [],
                receivers: receivers, procedureNames: [], stepResults: [:], implicitSteps: [:], linkedCalls: [:],
                diagnostics: issues, unresolved: [])
        }
        let source = declaration.detached
        let folded = OperatorTable.standardOperators.foldAll(source) { _ in }.as(StructDeclSyntax.self) ?? source
        // Use the module reader's helper resolution. A library enum supplies functions,
        // never a value type. A partial read still cannot justify a write set.
        let declarations = sharedSources.compactMap { source -> DeclSyntax? in
            let parsed = parse(source)
            let tree = OperatorTable.standardOperators.foldAll(parsed) { _ in }.as(SourceFileSyntax.self) ?? parsed
            return tree.statements.first?.item.as(DeclSyntax.self)
        }
        let libraries = declarations.compactMap { $0.as(EnumDeclSyntax.self) }.filter { $0.attributes.has(Vocabulary.library) }
        let shared = declarations.filter { $0.as(EnumDeclSyntax.self)?.attributes.has(Vocabulary.library) != true }
        var reader = ModelReader(file: declaration.name.text, shared: libraries)
        reader.declarationOnly = true
        reader.linksGiven = linksGiven
        if !shared.isEmpty, let types = SharedTypes(module: "SwiftTLALinked", declarations: shared) { reader.imports = [types] }
        let result = readNested(folded, header: header, into: &reader)
        let unresolved = reader.refusals.map { refusal in diagnostic(refusal, in: declaration) }
        // A step body is not lowered, so nothing after the macro reads its names. A field whose type a sibling declares
        // may be out of scope here, so a name the model declares stays unresolved.
        let definite = zip(reader.refusals, unresolved).filter { refusal, issue in
            refusal.definite && inStep(issue.node) && !declaresMember(issue.node.trimmedDescription, in: declaration)
        }.map(\.1)
        var checked = DeclarationResult(header: header, model: result?.model, claimIndices: result?.claimIndices ?? [:],
            processes: reader.resolvedProcesses, receivers: receivers, procedureNames: reader.procedureNames,
            stepResults: reader.stepResults, implicitSteps: reader.implicitSteps,
            linkedCalls: reader.linkedCalls,
            diagnostics: definite, unresolved: unresolved, undeclared: definite)
        checked.libraryBodies = reader.libraryBodies
        checked.serviceSteps = reader.serviceSteps
        checked.mostSends = result?.mostSends ?? [:]
        // A name only another file declares stops the read here, though the steps' shape is plain. Read that shape.
        if result?.model == nil, !reader.refusals.isEmpty, reader.refusals.allSatisfy({ !$0.definite }) {
            var shape = ModelReader(file: declaration.name.text, shared: libraries)
            shape.declarationOnly = true
            shape.linksGiven = reader.linksGiven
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
