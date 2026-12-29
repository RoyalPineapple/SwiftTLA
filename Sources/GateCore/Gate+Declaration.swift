import SwiftDiagnostics
import SwiftOperators
import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLACompilerStack

extension ModelReader {
    /// Preserve the concrete declaration result for both engine expansion and bound receivers.
    func declarationResult(
        header: Gate.ModelHeader, result: Read?, receivers: [Int: String],
        definite: [SwiftDiagnostics.Diagnostic] = [], unresolved: [SwiftDiagnostics.Diagnostic] = []
    ) -> Gate.DeclarationResult {
        var checked = Gate.DeclarationResult(header: header, model: result?.model, claimIndices: result?.claimIndices ?? [:],
            processes: resolvedProcesses, receivers: receivers, procedureNames: procedureNames,
            stepResults: stepResults, implicitSteps: implicitSteps, linkedCalls: linkedCalls,
            diagnostics: definite, unresolved: unresolved, bodyErrors: definite)
        if let result {
            checked.bindSites(of: result.member, local: resolvedSites)
            checked.effects = result.effects
            checked.bindSteps(of: result.model)
        }
        checked.libraryBodies = libraryBodies
        checked.usedSharedValues = usedSharedValues
        checked.serviceSteps = serviceSteps
        return checked
    }
}

extension Gate {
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
        static func template(_ header: ModelHeader, receivers: [Int: String]) -> Self {
            .init(header: header, model: nil, claimIndices: [:], processes: [],
                receivers: receivers, procedureNames: [], stepResults: [:], implicitSteps: [:], linkedCalls: [:],
                diagnostics: [], unresolved: [])
        }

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
        /// Includes enum case and constructor references with no explicit type annotation.
        package var usedSharedValues: Set<String> = []
        /// Storage compatibility alone is safe to retain for an awaiting
        /// continuation. It supplies neither an action body nor a write proof.
        fileprivate var continuationFits = false
        /// A local storage surface keeps the checked owner's operation and field IDs.
        /// Its own storage ordinals belong only to the generated layout.
        package private(set) var resolvedOwner: Model?

        /// Any missing body keeps rollback isolation. An unknown input can make a choice.
        package private(set) var inPlaceSteps: Set<String> = []
        package private(set) var pickingSteps: Set<String> = []
        package private(set) var choosingInputs: Set<String>?
        package private(set) var stillSteps: Set<String> = []
        package private(set) var writtenFields: [String: Set<String>] = [:]

        /// All sites of a method must agree on what Swift can do without a trial or a comparison.
        /// Inspect the checked step, including synchronous handlers, once for all of those decisions.
        fileprivate mutating func bindSteps(of model: Model) {
            func local(_ field: Model.Field.Storage) -> Bool {
                switch field {
                case .linked, .queue: false
                case .owned(let parts): parts.allSatisfy(local)
                case .state, .position, .carried, .effects: true
                }
            }
            let closed = model.pools.isEmpty && model.fields.allSatisfy { local($0.storage) }
            let turns = Set(model.processes.flatMap(\.steps))
            var commitments: [String: Bool] = [:]
            choosingInputs = []
            let methods = Dictionary(grouping: model.actions.indices) { model.actions[$0].name.unescapedSwift }
            for (name, indices) in methods {
                var inPlace = true, picking = false, still = true, ownWrites = true
                var writes: Set<String> = []
                for index in indices {
                    var picks = false, requests = false, asserts = false
                    func visit(_ body: [Stmt]) {
                        for statement in body {
                            switch statement {
                            case .assign(let field, _, _):
                                let slot = model.fields[field.index]
                                if slot.storage == .position { continue }
                                still = false
                                switch slot.storage {
                                case .effects: break
                                case .state: writes.insert(slot.name.unescapedSwift)
                                default: ownWrites = false
                                }
                            case .send: still = false; ownWrites = false
                            case .request: still = false; requests = true
                            case .branch(_, let yes, let no, _): visit(yes); visit(no)
                            case .pick: picks = true
                            case .assertion: asserts = true
                            case .when, .local: break
                            }
                        }
                    }
                    // The initial reset belongs to the machine. A refusal after it has not changed the author.
                    var body = model.actions[index].body
                    if case .assign(let field, _, _)? = body.first, model.fields[field.index].storage == .effects {
                        body.removeFirst()
                    }
                    visit(body)
                    let safe = StmtReader.canRunInPlace(body, allowingPicks: picks)
                    picking = picking || picks
                    inPlace = inPlace && safe
                    guard !turns.contains(index) else { continue }
                    if picks { choosingInputs?.insert(name) }
                    // The checker can see a captured assertion after the Swift call returns.
                    commitments[name] = (commitments[name] ?? closed) && safe && !asserts && !requests && !picks
                }
                if inPlace {
                    if picking { pickingSteps.insert(name) } else { inPlaceSteps.insert(name) }
                }
                if still { stillSteps.insert(name) }
                if ownWrites { writtenFields[name] = writes }
            }
            for index in model.actions.indices where !turns.contains(index) {
                let name = model.actions[index].name.unescapedSwift
                if let safe = commitments.removeValue(forKey: name) { inputCommitments.append((name, safe)) }
            }
        }

        /// Authored member ordinal to checked claim index, including any preceding member claims.
        package let claimIndices: [Int: Int]
        /// The model's own processes in reading order.
        package var processes: [Model.Process]
        /// Direct calls for Swift signatures, including when a sibling type is not in scope.
        let receivers: [Int: String]

        /// Rebind only the exact receivers checked by the authoring pass, never every use of a service name.
        package func receiverIDs(in declaration: StructDeclSyntax) -> Set<SyntaxIdentifier> {
            let start = declaration.positionAfterSkippingLeadingTrivia
            return Set(receivers.compactMap { offset, spelling in
                let location = start.advanced(by: offset)
                guard let token = declaration.token(at: location), token.positionAfterSkippingLeadingTrivia == location,
                      (token.identifier?.name ?? token.text) == spelling else { return nil }
                return token.id
            })
        }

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
        /// The attached macro cannot resolve imported types or static helpers.
        /// The full target supplies their checked operation witnesses.
        package var needsTargetNames = false
        /// Body errors that stop the source driver too, even when it leaves the authoring rules to the macro.
        package var bodyErrors: [SwiftDiagnostics.Diagnostic] = []

        /// Rebind the native field layout to the checked owner. Removed members shift property
        /// ordinals and a generated return in a placeholder step can shift subsequent method keys.
        /// The original action domains, process plans and facts about writes stay on the owner.
        package func nativeSurface(
            of declaration: StructDeclSyntax, keeping ordinals: [Int], in view: StructDeclSyntax, memberSteps: [String]
        ) throws(HeaderError) -> Self {
            guard let header else {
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
            // A detached caller retains its continuation even if Swift hides a sibling.
            // A member step runs on the whole holder, never on this storage view.
            if model == nil, !memberSteps.isEmpty {
                for index in result.processes.indices {
                    guard var plan = result.processes[index].plan else { continue }
                    for turn in plan.turns.indices where memberSteps.contains(plan.turns[turn].name) {
                        plan.turns[turn].asksEnabledness = false
                    }
                    result.processes[index].plan = plan
                }
            }
            result.inPlaceSteps = inPlaceSteps
            result.pickingSteps = pickingSteps
            result.choosingInputs = choosingInputs
            result.stillSteps = stillSteps
            result.writtenFields = writtenFields
            result.resolvedOwner = model
            result.sites = sites
            result.enabledSites = enabledSites.filter { $0.site.path.isEmpty }
            result.queriedSites = queriedSites.filter { $0.site.path.isEmpty }
            result.inputs = self.inputs
            result.libraryBodies = libraryBodies
            result.usedSharedValues = usedSharedValues
            result.serviceSteps = serviceSteps
            return result
        }
    }

    package static func foldedLink(_ syntax: DeclSyntax) -> DeclSyntax {
        OperatorTable.standardOperators.foldAll(syntax) { _ in }.as(DeclSyntax.self) ?? syntax
    }

    package static func declarations(_ sources: [String]) -> [DeclSyntax] {
        sources.compactMap { text in
            let file = parse(text)
            let folded = OperatorTable.standardOperators.foldAll(file) { _ in }.as(SourceFileSyntax.self) ?? file
            return folded.statements.first?.item.as(DeclSyntax.self)
        }
    }

    /// Keep the original syntax for Fix-Its. Only the expression reader needs folded operators.
    package static func check(declaration: StructDeclSyntax, nestedInModel: Bool = false,
                              shared: [DeclSyntax] = []) -> DeclarationResult {
        CompilerStack.run {
            read(declaration: declaration, nestedInModel: nestedInModel, sharedSources: shared)
        }
    }

    private static func read(
        declaration: StructDeclSyntax, nestedInModel: Bool,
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
            return .template(header, receivers: receivers)
        }
        let source = declaration.detached
        let folded = OperatorTable.standardOperators.foldAll(source) { _ in }.as(StructDeclSyntax.self) ?? source
        // Use the module reader's helper resolution. A library enum supplies functions,
        // never a value type. A partial read still cannot justify a write set.
        let libraries = declarations.compactMap { $0.as(EnumDeclSyntax.self) }.filter { $0.attributes.has(Vocabulary.library) }
        let shared = declarations.filter { $0.as(EnumDeclSyntax.self)?.attributes.has(Vocabulary.library) != true }
        var reader = ModelReader(file: declaration.name.text, shared: libraries)
        reader.declarationOnly = true
        if !shared.isEmpty, let types = SharedTypes(module: "SwiftTLALinked", declarations: shared) { reader.imports = [types] }
        let result = readNested(folded, header: header, into: &reader)
        let unresolved = reader.refusals.map { refusal in diagnostic(refusal, in: declaration) }
        // A step body is not lowered, so nothing after the macro reads its names. A field whose type a sibling declares
        // may be out of scope here, so a name the model declares stays unresolved.
        let definite = zip(reader.refusals, unresolved).filter { refusal, issue in
            switch refusal.evidence {
            case .unresolved, .targetName: false
            case .missingName: inStep(issue.node) && !declaresMember(issue.node.trimmedDescription, in: declaration)
            case .writeOrder: true
            }
        }.map(\.1)
        var checked = reader.declarationResult(header: header, result: result,
            receivers: receivers, definite: definite, unresolved: unresolved)
        checked.needsTargetNames = reader.needsTargetBody || zip(reader.refusals, unresolved).contains { refusal, issue in
            refusal.evidence == .targetName && !declaresMember(issue.node.trimmedDescription, in: declaration)
        }
        checked.continuationFits = reader.resolvedStorage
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
            guard let nested = member.decl.as(StructDeclSyntax.self), modelAttribute(in: nested) != nil,
                  let header = try? modelHeader(nested) else { continue }
            var child = ModelReader(file: reader.file, shared: reader.shared)
            child.declarationOnly = reader.declarationOnly
            child.imports = reader.imports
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
    /// Whether the model's machine loads from the author's struct alone (`SwiftEmitter.holdsControls`), so that the one
    /// runtime can take its steps on the struct: the struct's fields, the position of at most one process, each place
    /// the process stands at one case of its `Position`, the requests of the last step, and the values the process
    /// keeps between its turns: its locals, procedure slots, stack and waiting flag (`SwiftEmitter.keptFields`).
    /// Forwarded results and process families still require other storage.
    package var loadsFromStruct: Bool {
        guard diagnostics.isEmpty else { return false }
        guard let model else { return continuationFits }
        return Self.canStoreFields(model.fields, processes: processes, system: header?.isSystem == true)
    }

    static func canStoreFields(_ fields: [Model.Field], processes: [Model.Process], system: Bool) -> Bool {
        for field in fields {
            switch field.storage {
            case .state, .position, .carried, .effects: continue
            case .queue, .linked, .owned: if !system { return false }
            }
        }
        let carried = Set(fields.indices.filter { fields[$0].storage == .carried })
        if !carried.isEmpty {
            var stored: Set<Int> = []
            for process in processes {
                guard let plan = process.plan else { return false }
                for local in plan.locals {
                    stored.insert(local.field.index)
                    if local.start != nil || local.storedAsArray { continue }
                    // A family keeps one optional result per member, indexed like its position.
                    let result = ModelType.optional(local.type)
                    let storage = process.family.map { ModelType.dictionary($0.type, result) } ?? result
                    guard fields[local.field.index].type == storage else { return false }
                }
                if let waiting = plan.waiting { stored.insert(waiting.index) }
            }
            guard stored == carried else { return false }
        }
        return processes.allSatisfy { process in
            let names = process.positions.cases.map(\.text)
            return Set(names).count == names.count
        }
    }
}
