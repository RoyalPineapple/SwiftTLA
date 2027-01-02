import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLA
import enum SwiftTLAGateCore.Gate
import struct SwiftTLACheckedModel.Model

/// Bind roles, handlers and the holder's own declarations on the original
/// syntax. The same checked owner supplies storage, input and process facts.
package enum WiredSystemSyntax {
    package struct System: Sendable {
        /// A dependency-bound extension lives in a separate file of the same module.
        /// Access private roles and output handlers through their declaring type.
        package var targetBinding = false
        /// The members whose owned state alone cannot rebuild them (`Gate.DeclarationResult.unloadableRoles`).
        package var unloadableRoles: Set<String> = []
        package var reads = Gate.EnabledReads()
        package func storage(_ name: String) -> String {
            targetBinding ? "_swiftTLARole_" + name : "_" + name
        }
        package func handlerCall(_ name: String) -> String {
            targetBinding ? Gate.Record.stepAccess(name) : name
        }

        package struct Member {
            /// The stored property: the member's role.
            package let handle: String
            /// The member's model type, as the system spells it: `Phone` or `Devices.Phone`.
            package let typeName: String
            package let site: Syntax
            /// The member's Configuration, as the system builds the member: one argument for each of its
            /// configuration fields, by label. Nil for a member built with no arguments, which has no Configuration.
            package let configuration: [ConfigurationArgument]?
            /// Whether the member is a `@Linked`: it runs on its own, and a wire touching it is in flight. A `@Owned` runs
            /// inside the run of the input that caused its steps.
            package let isLinked: Bool
            /// Only a physical linked endpoint creates queues. Required links inherit both widths.
            package var widths = Gate.LinkWidths()
            /// Whether the member is a dictionary of copies of the model, `[MemberID<Device>: Device]`, keyed by ids
            /// the app makes.
            package var isCopies = false
            package var requiresLink = false
            package var supplied = false
            package var bindings: [Binding] = []
        }

        package struct Binding {
            package let label: String
            package let target: String
            package let site: Syntax
        }

        /// One argument of a member's init: a configuration field of the member, and the system's value for it.
        package struct ConfigurationArgument {
            package let label: String
            package let value: Gate.ConfigurationValue

            /// The argument in Swift, `label: value`, reading a system field from `configuration`.
            package func swift(reading configuration: String, fields: Set<String> = []) -> String {
                let swiftValue = switch value {
                case .field(let field): "\(configuration).`\(field)`"
                case .literal(let literal): literal
                case .projected(let expression): Gate.boundValue(expression, fields: fields, reading: configuration)
                }
                return "\(label): \(swiftValue)"
            }
        }

        /// One of the system's own configuration fields: a stored `let` without a value.
        package struct ConfigurationField {
            package let name: String
            package let type: String
        }

        package enum ClaimKind {
            case invariant, move, reachable, temporal
            case assumption, constraint
            /// A temporal word on a Bool property: the property is the formula's leaf, and `@LeadsTo` names its start.
            case marked(word: String, source: String?)
            /// The checked map's fixed domain. Omitted keys mean every case of the key type.
            case perId(word: String, key: TypeSyntax, ids: ExprSyntax?)
            case refinement(target: String, behavior: Model.Refinement.Behavior, roles: [String: String], formalName: String)
        }

        package enum Observation: String {
            case fields, pending, idle
        }

        package struct Claim {
            package let kind: ClaimKind
            package let name: String
            package let formalName: String
            package var observation: TemporalSyntax?
            package let declaration: VariableDeclSyntax
            package var observesSystem: Observation = .fields
            /// Nil when the attached expansion has no checked dependency row for this getter.
            package var needsOwnerProbe: Bool?
        }

        /// The holder's transition predicates compare complete values, including the members.
        package struct ActionConstraint {
            package let check: Gate.CheckingDeclaration
            package let declaration: FunctionDeclSyntax
            package var observesSystem: Observation = .fields
        }

        /// The holder's storage and dispatch metadata, projected from the checked declaration.
        package struct Own {
            /// Turn references bind to the original methods, including calls to owned members.
            let declaration: StructDeclSyntax
            /// Positions in the original declaration that contribute native layout.
            let layout: Set<Int>
            /// The holder's authored process contributes internal turns.
            package let hasProcess: Bool
            /// The `@Action` methods, by Swift name, in the order written. Each is an input of the model.
            package let actions: [String]
            package let ownedHandles: [String]
            /// Process steps of the holder that call or read an owned member.
            package let memberSteps: Set<String>
            package let checked: Gate.DeclarationResult
            /// Inputs reaching another role can make choices in its handlers.
            package var memberActions: Set<String> = []
            /// Choices in actions, helpers and handlers.
            package var chooses = false
        }

        package let members: [Member]
        package let requirements: [Member]
        /// The `@Outputs(of: \.member)` methods: each takes every output of its member, in a step of the model's own.
        package let handlers: [Handler]
        /// Functions that send through each validated door, in source order.
        package let sendSites: [String: [String]]
        /// Authored operation names sent directly through each door. An unknown send has a present key and nil value.
        package let sentOperations: [String: Set<String>?]
        /// The holder's bound declarations precede its members. Own storage has those claims removed.
        package let header: Gate.ModelHeader
        package let claims: [Claim]
        package let actionConstraints: [ActionConstraint]
        package var queriesOwner: Bool {
            queriesOwnTurn || claims.contains(where: needsOwnerProbe)
        }
        package var queriesOwnTurn = false

        /// The attached macro may see a declaration without its siblings. In that case bind
        /// the typed owner context lazily: only a local request can invoke it. A member
        /// operation uses its own checked selector, and a field read runs no turn.
        package func needsOwnerProbe(_ claim: Claim) -> Bool {
            if let resolved = claim.needsOwnerProbe { return resolved }
            guard holdsOnlyOwned, let own else { return false }
            return !own.actions.isEmpty || own.hasProcess
        }

        package var enabledMembers: [Gate.EnabledSite] = []
        package var needsEnabledReceipt = false
        package let own: Own?
        /// One decision for direct startup, typed dispatch and generated conformance.
        /// A wrapper with no state or actions of its own still takes all of its children's turns.
        package var holdsOnlyOwned: Bool {
            requirements.isEmpty && sendSites.isEmpty && !members.isEmpty
                && members.allSatisfy { !$0.isLinked && !$0.requiresLink }
        }
        /// The system's own configuration fields, in the order written. Its members' Configurations are built from them.
        package let configuration: [ConfigurationField]
        /// Configuration is stored in field order. An authored init may take those labels in a different order.
        package let startParameters: [String]
    }

    /// The role of the model's own part, as a box of its system: `self`.
    package static let ownRole = Gate.EnabledSite.ownRole

    /// One `@Outputs(of: \.member) mutating func name(_ output: Member.Output)` method: it takes every output of the
    /// member, as the member's typed `Output`, on the whole model. For an `@Owned` member it runs inside the step that
    /// makes the output; for a `@Linked` member the output is in flight, and the method is a later step of its own.
    package struct Handler {
        package let memberHandle: String
        /// The method's Swift name.
        package let method: String
        package let declaration: FunctionDeclSyntax
        /// The outputs whose case of the method's `switch` only breaks: they wait in no queue and make no step, as
        /// the member had not made them.
        package let dropped: [String]
    }

    /// A peer goes through the front door: the model does not own it, so its own actions, steps and helpers reach it
    /// only through its door and its @Outputs method, never by calling it or reading it.
    /// `removed` holds the parts that are no own code (members, the init that builds the members).
    private static func checkLinkedReachedByFrontDoor(_ system: StructDeclSyntax, peers: Set<String>,
                                                      handlers: [Handler], removed: Set<SyntaxIdentifier>,
                                                      receivers: Set<SyntaxIdentifier>) throws
        -> (sites: [String: [String]], operations: [String: Set<String>?]) {
        guard !peers.isEmpty else { return ([:], [:]) }
        var sites: [String: [String]] = [:]
        var operations: [String: Set<String>?] = [:]
        for item in system.memberBlock.members where !removed.contains(Syntax(item.decl).id) {
            let finder = LinkedReferenceFinder(peers: peers, receivers: receivers)
            // An `@Outputs(of: \Self.chime)` names its member in the attribute: only the method's body is own code.
            let handler = handlers.first { $0.declaration.id == item.decl.id }
            if let handler {
                handler.declaration.body.map { finder.walk($0) }
            } else {
                finder.walk(item.decl)
            }
            if let function = item.decl.as(FunctionDeclSyntax.self) {
                let origin = handler?.memberHandle ?? ownRole
                for role in finder.sends {
                    sites[role, default: []].append(origin + "." + function.name.text)
                }
            }
            operations.merge(finder.operations, uniquingKeysWith: unionSendOperations)
            if let found = finder.found {
                let name = found.baseName.text
                if name.hasPrefix("$") || name.hasPrefix("_") {
                    throw SourceParseDiagnostic(message: "An @Linked member runs independently. Check its state inside "
                        + "that member, or handle its output here.", source: found)
                }
                throw SourceParseDiagnostic(message: "'\(name)' is @Linked: the model does not own it, so its own code "
                    + "cannot call it or read it. Send it an action with $\(name).send(_:), and take its outputs in an "
                    + "@Outputs method. Mark it @Owned to own it.", source: found)
            }
        }
        return (sites, operations)
    }

    private static func unionSendOperations(_ earlier: Set<String>?, _ later: Set<String>?) -> Set<String>? {
        guard let earlier, let later else { return nil }
        return earlier.union(later)
    }

    /// Finds the first use of a peer's name as a value: `chime`, `self.chime`, but not `other.chime`.
    private final class LinkedReferenceFinder: SyntaxVisitor {
        let peers: Set<String>
        var found: DeclReferenceExprSyntax?
        var sends = Set<String>()
        var operations: [String: Set<String>?] = [:]

        private let receivers: Set<SyntaxIdentifier>

        init(peers: Set<String>, receivers: Set<SyntaxIdentifier>) {
            self.receivers = receivers
            self.peers = peers
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            if receivers.contains(node.baseName.id) { return .skipChildren }
            let name = node.baseName.text
            if found == nil, name.hasPrefix("_"), peers.contains(String(name.dropFirst())) {
                found = node
                return .skipChildren
            }
            if found == nil, name.hasPrefix("$"), peers.contains(String(name.dropFirst())) {
                let base: Syntax
                if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id {
                    guard member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else {
                        return .skipChildren
                    }
                    base = Syntax(member)
                } else {
                    base = Syntax(node)
                }
                if let access = base.parent?.as(MemberAccessExprSyntax.self) {
                    let method = access.declName.baseName.text
                    if method == "send" {
                        let role = String(name.dropFirst())
                        if let call = access.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == access.id {
                            sends.insert(role)
                            record(operation: operation(of: call), for: role)
                        } else {
                            record(operation: nil, for: role)
                        }
                    } else if !["insert", "removeValue"].contains(method) {
                        found = node
                    }
                } else {
                    // A door used as a value may be sent through another expression.
                    record(operation: nil, for: String(name.dropFirst()))
                }
                return .skipChildren
            }
            guard found == nil, peers.contains(node.baseName.text) else { return .skipChildren }
            if let access = node.parent?.as(MemberAccessExprSyntax.self), access.declName.id == node.id {
                guard let base = access.base?.as(DeclReferenceExprSyntax.self), base.baseName.tokenKind == .keyword(.self)
                else { return .skipChildren }
            }
            found = node
            return .skipChildren
        }

        private func operation(of send: FunctionCallExprSyntax) -> String? {
            guard send.arguments.count == 1, let argument = send.arguments.first, argument.label == nil,
                  send.trailingClosure == nil, send.additionalTrailingClosures.isEmpty else { return nil }
            let expression = argument.expression.as(FunctionCallExprSyntax.self)?.calledExpression ?? argument.expression
            guard let access = expression.as(MemberAccessExprSyntax.self), access.base == nil,
                  access.declName.argumentNames == nil else { return nil }
            return access.declName.baseName.sourceIdentifierName
        }

        private func record(operation: String?, for role: String) {
            operations.merge([role: operation.map { Set([$0]) }], uniquingKeysWith: WiredSystemSyntax.unionSendOperations)
        }
    }

    private static func systemClaim(
        _ variable: VariableDeclSyntax, index: Int, header: Gate.ModelHeader, owner: StructDeclSyntax
    ) throws -> System.Claim? {
        if let projection = header.refinements[index] {
            guard projection.bind(to: variable) != nil else { throw ModelMacroError.invalidHost }
            var roles: [String: String] = [:]
            for field in projection.fields {
                if let source = field.member { roles[field.label] = String(source.drop(while: { $0 == "$" })) }
            }
            let kind = System.ClaimKind.refinement(target: projection.target, behavior: projection.behavior,
                roles: roles, formalName: projection.formalName)
            return .init(kind: kind, name: projection.name.unescapedSwift, formalName: projection.formalName,
                declaration: variable)
        }
        guard let check = header.checks[index] else { return nil }
        // A Bool getter may bind locals. The gate checks its complete body and the machine calls it by name.
        guard let body = variable.bindings.first?.accessorBlock?.getterBody, !body.isEmpty else {
            throw SourceParseDiagnostic(message: check.role.propertyForm, source: variable)
        }
        let kind: System.ClaimKind
        switch check.role {
        case .invariant: kind = check.readsPrevious ? .move : .invariant
        case .assumption: kind = .assumption
        case .constraint: kind = .constraint
        case .reachable: kind = .reachable
        case .temporal: kind = .temporal
        default:
            guard let word = check.role.temporalWord else { return nil }
            let result = (variable.bindings.first?.typeAnnotation?.type).flatMap(Gate.PerIdClaim.Result.init)
            switch result {
            case .fromState:
                throw SourceParseDiagnostic(message: "In a model with members, a claim per id asks about the same ids in every "
                    + "state: return `TotalMap<Customer, Bool>` and write `TotalMap { customer in condition }`.", source: variable)
            case .fixed(let key):
                guard let expression = singleExpression(in: body), let map = Gate.PerIdClaim(totalMap: expression) else {
                    throw SourceParseDiagnostic(message: Gate.PerIdClaim.form, source: body)
                }
                kind = .perId(word: word, key: key, ids: map.ids)
            case nil:
                kind = .marked(word: word, source: check.source?.baseName.text)
            }
        }
        var observation: TemporalSyntax?
        if case .temporal = kind {
            guard let expression = singleExpression(in: body), let checked = TemporalSyntax(expression, owner: owner) else {
                throw SourceParseDiagnostic(message: "Write the claim as one temporal expression over the model's state.", source: variable)
            }
            observation = checked
        }
        if check.readsPrevious && check.role != .invariant {
            throw SourceParseDiagnostic(message: Gate.previousOnlyInChecks, source: variable)
        }
        let name = check.name.unescapedSwift
        return .init(kind: kind, name: name, formalName: check.name.tla ?? name, observation: observation, declaration: variable)
    }

    /// The one expression of a getter body: `a` or `return a`.
    private static func singleExpression(in statements: CodeBlockItemListSyntax) -> ExprSyntax? {
        guard statements.count == 1, let statement = statements.first else { return nil }
        switch statement.item {
        case .expr(let expression): return expression
        case .stmt(let statement):
            if let returned = statement.as(ReturnStmtSyntax.self) { return returned.expression }
            return statement.as(ExpressionStmtSyntax.self)?.expression
        default: return nil
        }
    }

    /// The names of the checks every system with wires has.
    package static let builtInCheckNames: Set<String> = [SystemFormalNames.overfillCheckName,
                                                         SystemFormalNames.unacceptedCheckName,
                                                         SystemFormalNames.stuckCheckName]

    private static let shapeMessage = "A model with members declares each member as `@Owned private(set) var name = Model()` "
        + "and takes its outputs in an @Outputs(of: \\Self.name) method. Its other stored properties and its @Action methods "
        + "are its own."

    private struct MemberSite {
        let variable: VariableDeclSyntax
        let binding: PatternBindingSyntax
        let name: String
        let role: Gate.MemberRole
        let supplied: IdentifierTypeSyntax?
    }

    /// The model with members written in `declaration`, or nil when it has none.
    package static func read(_ declaration: some DeclGroupSyntax, checked: Gate.DeclarationResult) throws -> System? {
        guard checked.header?.isSystem ?? Gate.hasMembers(declaration) else { return nil }
        guard let system = declaration.as(StructDeclSyntax.self) else {
            throw SourceParseDiagnostic(message: "Declare a system as a struct holding its models.", source: declaration)
        }
        // The stored properties and the claims. Everything else is the own part's.
        var stored: [(variable: VariableDeclSyntax, binding: PatternBindingSyntax, name: String)] = []
        var marked: [MemberSite] = []
        guard let header = checked.header else {
            if let issue = checked.diagnostics.first {
                throw SourceParseDiagnostic(message: issue.message, source: issue.node)
            }
            throw ModelMacroError.invalidHost
        }
        let queried = checked.queriedSites
        let dependencies = checked.model?.claimDependencies

        var claims: [System.Claim] = []
        var actionConstraints: [System.ActionConstraint] = []
        var handlers: [Handler] = []
        for (index, item) in system.memberBlock.members.enumerated() {
            if let handler = header.outputHandlers[index], let method = item.decl.as(FunctionDeclSyntax.self) {
                handlers.append(Handler(memberHandle: handler.handle, method: method.name.sourceIdentifierName,
                    declaration: method, dropped: handler.dropped))
                continue
            }
            if let check = header.checks[index], check.role == .actionConstraint {
                guard let method = item.decl.as(FunctionDeclSyntax.self) else { throw ModelMacroError.invalidHost }
                actionConstraints.append(.init(check: check, declaration: method))
                continue
            }
            guard let variable = item.decl.as(VariableDeclSyntax.self) else { continue }
            if var claim = try systemClaim(variable, index: index, header: header, owner: system) {
                if let id = checked.claimIndices[index],
                   let facts = dependencies?[id], let inputs = checked.authoredInputs?.indices {
                    claim.needsOwnerProbe = facts.inputs.enabled.contains { action in
                        inputs.contains(action.index) || checked.turnActions.contains(action.index)
                    }
                }
                claims.append(claim)
                continue
            }
            guard !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
                  variable.bindings.count == 1, let binding = variable.bindings.first, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName else { continue }
            if let role = header.memberRoles[index] {
                marked.append(.init(variable: variable, binding: binding, name: name, role: role, supplied: header.suppliedType(at: index)))
            } else {
                stored.append((variable, binding, name))
            }
        }
        // The system's own claims and its built-in checks share one property type. Swift keeps a claim's name apart
        // from the roles: both are properties of the system.
        for claim in claims where builtInCheckNames.contains(claim.name) {
            throw SourceParseDiagnostic(message: "Give the claim '\(claim.name)' a name that is not a built-in check "
                + "(\(builtInCheckNames.sorted().joined(separator: ", "))).", source: claim.declaration)
        }
        // The system's own configuration: each stored `let` without a value that is no member. Its init sets them and
        // builds the members that have no value of their own.
        let configuration = try stored.filter { field in
            field.variable.bindingSpecifier.tokenKind == .keyword(.let) && field.binding.initializer == nil
        }.map { field -> (field: System.ConfigurationField, site: SyntaxIdentifier) in
            guard let type = field.binding.typeAnnotation?.type else {
                throw SourceParseDiagnostic(message: "Give the configuration field '\(field.name)' a type.", source: field.variable)
            }
            return (.init(name: field.name, type: type.trimmedDescription), field.variable.id)
        }
        let built: Gate.Initialization
        do { built = try header.initialization(in: system) } catch {
            throw SourceParseDiagnostic(message: error.message, source: error.source)
        }
        let startParameters = built.initializer?.signature.parameterClause.parameters.map { $0.firstName.sourceIdentifierName }
            ?? configuration.map(\.field.name)
        let members = try marked.map {
            try member($0.variable, binding: $0.binding, name: $0.name, role: $0.role,
                copiesOf: header.copyType(of: $0.name), in: system, built: built.members[$0.name], supplied: $0.supplied)
        }
        // A template has Swift storage and typed accessors. No member call,
        // service route, claim dependency or continuation is resolved here.
        if header.parameters.isTemplate, checked.model == nil {
            guard members.allSatisfy({ !$0.isLinked && !$0.isCopies }) else {
                throw SourceParseDiagnostic(message: "Supply single @Owned members to a generic holder.", source: system.name)
            }
            return System(reads: Gate.EnabledReads(system), members: members, requirements: [], handlers: handlers, sendSites: [:],
                sentOperations: [:], header: header, claims: claims, actionConstraints: actionConstraints,
                own: nil, configuration: configuration.map(\.field), startParameters: startParameters)
        }
        let requirements = members.filter(\.requiresLink)
        let instances = members.filter { !$0.requiresLink }
        for member in instances {
            for link in member.bindings {
                guard let target = members.first(where: { $0.handle == link.target }), target.isLinked, !target.isCopies,
                      member.handle != target.handle else {
                    throw SourceParseDiagnostic(message: "Supply '\(link.label)' with a different @Linked instance declared here.",
                                                source: link.site)
                }
            }
        }
        let fields = Set(configuration.map(\.field.name))
        for member in members {
            for argument in member.configuration ?? [] {
                if case .field(let field) = argument.value, !fields.contains(field) {
                    throw SourceParseDiagnostic(message: "'\(field)' is not a configuration field of "
                        + "'\(system.name.text)'. Build the member '\(member.handle)' from configuration fields and "
                        + "literals.", source: member.site)
                }
            }
        }
        // The own part is the rest: not the members, the @Outputs methods, the claims, the models declared inside, or the
        // configuration and the init that builds the members.
        let models = system.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .filter { Gate.modelAttribute(in: $0) != nil }.map { Syntax($0).id }
        let claimIDs = Set(claims.map { $0.declaration.id } + actionConstraints.map { $0.declaration.id })
        let removed = claimIDs.union(members.map(\.site.id)
            + models + configuration.map(\.site) + (built.initializer.map { [$0.id] } ?? [])
            + handlers.map { Syntax($0.declaration).id })
        // A handler is own code: it may not call or read a linked member either.
        let receivers = checked.receiverIDs(in: system)
        let sendSites = try checkLinkedReachedByFrontDoor(system, peers: Set(members.filter(\.isLinked).map(\.handle)), handlers: handlers,
            removed: removed.subtracting(claimIDs).subtracting(handlers.map { $0.declaration.id }), receivers: receivers)
        // Include claims in the same transitive dependency analysis as the
        // actions. A field-only getter must not evaluate an unrelated turn.
        // SyntaxCollection.filter reparents the declarations. Keep the original IDs for both lookups below.
        let code = Array(system.memberBlock.members).filter { !removed.contains($0.decl.id) || claimIDs.contains($0.decl.id) }
        let observationUsers = try memberUsers(in: code, handles: Gate.systemObservations, receivers: receivers)
        func demand(_ id: SyntaxIdentifier) -> System.Observation {
            if observationUsers.idle.contains(id) { return .idle }
            return observationUsers.helpers.contains(id) ? .pending : .fields
        }
        for index in claims.indices {
            claims[index].observesSystem = demand(claims[index].declaration.id)
        }
        for index in actionConstraints.indices {
            actionConstraints[index].observesSystem = demand(actionConstraints[index].declaration.id)
        }
        // An attached expansion can lack a sibling body. Route its callers to
        // the owner just like other member users, including through helpers.
        // Only the gate's checked target can bind or reject the requested turn.
        var pending: Set<String> = []
        if checked.model == nil && members.contains(where: { !$0.isLinked }) {
            for item in code {
                guard let name = helperName(item.decl) else { continue }
                let use = PendingSelection(header)
                use.walk(item)
                if use.needsOwner { pending.insert(name) }
            }
        }
        let own = try ownPart(of: system, members: members, removed: removed, handlers: handlers,
                              checked: checked,
                              queries: (pending, observationUsers.actions),
                              receivers: receivers, settings: Set(configuration.map(\.site)))
        guard !members.isEmpty else {
            throw SourceParseDiagnostic(message: shapeMessage, source: system.name)
        }
        var wired = System(reads: Gate.EnabledReads(system), members: instances, requirements: requirements, handlers: handlers,
            sendSites: sendSites.sites,
            sentOperations: sendSites.operations,
            header: header, claims: claims, actionConstraints: actionConstraints,
            queriesOwnTurn: queried.contains { $0.site.path.isEmpty },
            enabledMembers: queried.filter { !$0.site.path.isEmpty }, needsEnabledReceipt: !pending.isEmpty, own: own,
            configuration: configuration.map(\.field), startParameters: startParameters)
        wired.unloadableRoles = checked.unloadableRoles
        return wired
    }

    /// The case of a system's `Action` that holds an inside step of the member `handle`, as the member's own action.
    package static func insideCaseName(_ handle: String) -> String { Gate.EnabledSite.insideCaseName(handle) }

    /// A stored property that holds one member model: `private(set) var phone = Phone()`.
    private static func member(_ variable: VariableDeclSyntax, binding: PatternBindingSyntax, name: String, role: Gate.MemberRole,
                               copiesOf: TypeSyntax?, in system: StructDeclSyntax, built: FunctionCallExprSyntax?,
                               supplied: IdentifierTypeSyntax?) throws -> System.Member {
        let notState = "'\(name)' is marked as a member, but it does not hold a model."
        guard !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
              binding.accessorBlock == nil else {
            throw SourceParseDiagnostic(message: notState + " " + shapeMessage, source: variable)
        }
        if let copiesOf {
            var result = try copies(variable, model: copiesOf.trimmedDescription, name: name, role: role)
            var previous: [String: String]?
            let model = String(copiesOf.trimmedDescription.split(separator: ".").last ?? "")
            let writes = Gate.copyWrites(in: system, copies: name, of: model)
            for construction in writes.constructors {
                var links: [String: String] = [:]
                var references: [System.Binding] = []
                for argument in construction.arguments {
                    guard let link = Gate.LinkedBinding(argument), links.updateValue(link.target, forKey: link.label) == nil else {
                        throw SourceParseDiagnostic(message: "Supply each required link once with a direct \\Self.$member path.", source: argument)
                    }
                    references.append(.init(label: link.label, target: link.target, site: Syntax(link.path)))
                }
                if let previous, previous != links {
                    throw SourceParseDiagnostic(message: "Use the same service bindings each time you insert into \(name).", source: construction)
                }
                previous = links
                result.bindings = references
            }
            if previous?.isEmpty == false, let indirect = writes.indirect {
                throw SourceParseDiagnostic(message: Gate.inPlaceCopies(name, of: model), source: indirect)
            }
            return result
        }
        if let supplied, built == nil, binding.initializer == nil {
            guard variable.bindingSpecifier.tokenKind == .keyword(.var), variable.modifiers.contains(where: {
                ["private", "fileprivate"].contains($0.name.text) && $0.detail?.detail.text == "set"
            }) else {
                throw SourceParseDiagnostic(message: "Use @Owned private(set) var \(name): \(supplied.trimmedDescription).", source: variable)
            }
            return .init(handle: name, typeName: supplied.trimmedDescription, site: Syntax(variable), configuration: nil,
                         isLinked: false, supplied: true)
        }
        // The member's type is the type its initial value is built with. Swift checks that the type is a model.
        if built != nil, binding.initializer != nil {
            throw SourceParseDiagnostic(message: "The member '\(name)' has a value and the init builds it again. "
                + "Build it in one place.", source: variable)
        }
        if built == nil, binding.initializer == nil, role.isLinked, let type = binding.typeAnnotation?.type {
            if role.bound != nil {
                throw SourceParseDiagnostic(message: "Set capacity at the @Linked constructor, not on a required link.", source: variable)
            }
            return .init(handle: name, typeName: type.trimmedDescription, site: Syntax(variable), configuration: nil,
                         isLinked: true, requiresLink: true)
        }
        guard let call = built ?? binding.initializer?.value.as(FunctionCallExprSyntax.self),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let typeName = typeSpelling(call.calledExpression) else {
            throw SourceParseDiagnostic(message: notState + " " + shapeMessage, source: variable)
        }
        // A member built with arguments has a Configuration: each argument is one of its configuration fields, and
        // its value is one of the system's own configuration fields (in the init) or a literal.
        var links: [System.Binding] = []
        let settings = try call.arguments.compactMap { argument -> System.ConfigurationArgument? in
            guard let label = argument.label?.text else {
                throw SourceParseDiagnostic(message: "Build the member '\(name)' with labeled arguments, one for each "
                    + "of its configuration fields.", source: argument)
            }
            if let path = argument.expression.as(KeyPathExprSyntax.self) {
                guard let link = Gate.LinkedBinding(argument), !links.contains(where: { $0.label == label }) else {
                    throw SourceParseDiagnostic(message: "Supply '\(label)' once with a direct \\Self.$member path.", source: path)
                }
                links.append(.init(label: label, target: link.target, site: Syntax(path)))
                return nil
            }
            return .init(label: label, value: .init(argument.expression))
        }
        let configuration = settings.isEmpty ? nil : settings
        if let root = typeName.split(separator: ".").first, Gate.systemTypes.contains(String(root)) {
            throw SourceParseDiagnostic(message: "Rename the model '\(typeName)': a system declares its own '\(root)'.",
                source: variable)
        }
        if let annotation = binding.typeAnnotation?.type, annotation.trimmedDescription != typeName {
            throw SourceParseDiagnostic(message: "Give the member '\(name)' one model type.", source: variable)
        }
        // `@Linked` locks the getter and gives no setter, so it needs no `private(set)`; its macro refuses one.
        guard variable.bindingSpecifier.tokenKind == .keyword(.var), role.isLinked || variable.modifiers.contains(where: {
            ["private", "fileprivate"].contains($0.name.text) && $0.detail?.detail.text == "set"
        }) else {
            throw SourceParseDiagnostic(message: "Declare the member as `private(set) var \(name) = \(typeName)()`: "
                + "only the system's checked steps change a member.", source: variable)
        }
        // A model declared inside the system is visible here. Swift rejects the same members declared elsewhere,
        // because they are not `SystemMemberModel`s. A wired model is a member like any other, and so is a model with a
        // @Process: its turns are inside steps of the system.
        if let model = system.memberBlock.members.lazy.compactMap({ $0.decl.as(StructDeclSyntax.self) })
            .first(where: { $0.name.sourceIdentifierName == typeName }), !Gate.hasMembers(model) {
            // A Configuration is a stored `let` without a value. A system gives its members none.
            let configured = model.memberBlock.members.contains { item in
                guard let field = item.decl.as(VariableDeclSyntax.self), field.bindingSpecifier.tokenKind == .keyword(.let),
                      !field.modifiers.contains(where: { $0.name.text == "static" }) else { return false }
                return field.bindings.contains { $0.initializer == nil && $0.accessorBlock == nil }
            }
            if configured && configuration == nil {
                throw SourceParseDiagnostic(message: "The member '\(name)' has a Configuration. Build it with a value "
                    + "for each configuration field: `\(typeName)(field: value)`.", source: variable)
            }
        }
        return .init(handle: name, typeName: typeName, site: Syntax(variable), configuration: configuration,
            isLinked: role.isLinked, widths: role.bound ?? .init(),
            bindings: links)
    }

    /// A stored dictionary of copies of one model: `@Owned private(set) var devices: [MemberID<Device>: Device] = [:]`.
    private static func copies(_ variable: VariableDeclSyntax, model: String, name: String,
                               role: Gate.MemberRole) throws -> System.Member {
        guard role.isLinked || variable.modifiers.contains(where: {
            ["private", "fileprivate"].contains($0.name.text) && $0.detail?.detail.text == "set"
        }) else {
            throw SourceParseDiagnostic(message: "Declare the copies as `@Owned private(set) var \(name): "
                + "[MemberID<\(model)>: \(model)] = [:]`: only the model's checked steps change a member.", source: variable)
        }
        if let root = model.split(separator: ".").first, Gate.systemTypes.contains(String(root)) {
            throw SourceParseDiagnostic(message: "Rename the model '\(model)': a system declares its own '\(root)'.",
                source: variable)
        }
        var member = System.Member(handle: name, typeName: model, site: Syntax(variable), configuration: nil,
            isLinked: role.isLinked, widths: role.bound ?? .init())
        member.isCopies = true
        return member
    }

    /// `Phone` or `Devices.Phone`: a type named by identifiers, without generic arguments.
    private static func typeSpelling(_ expression: ExprSyntax) -> String? {
        if let name = expression.as(DeclReferenceExprSyntax.self), name.argumentNames == nil {
            return name.baseName.text
        }
        guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              let base = member.base, let prefix = typeSpelling(base) else { return nil }
        return prefix + "." + member.declName.baseName.text
    }

    /// Identify native storage, input and turn declarations without changing any method bodies.
    private static func ownPart(of system: StructDeclSyntax, members: [System.Member], removed: Set<SyntaxIdentifier>,
                                handlers: [Handler], checked: Gate.DeclarationResult,
                                queries: (pending: Set<String>, observing: Set<SyntaxIdentifier>), receivers: Set<SyntaxIdentifier>,
                                settings: Set<SyntaxIdentifier>) throws -> System.Own? {
        let kept = Array(system.memberBlock.members).filter { !removed.contains($0.decl.id) }
        let functions = kept.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let actions = functions.filter { StructModelSyntax.attribute(named: "Action", in: $0.attributes) != nil }
        let processes = functions.filter { StructModelSyntax.attribute(named: "Process", in: $0.attributes) != nil }
        let hasProcess = !processes.isEmpty
        guard !actions.isEmpty || !handlers.isEmpty || hasProcess else {
            if let field = kept.compactMap({ $0.decl.as(VariableDeclSyntax.self) }).first(where: isStoredInstance) {
                throw SourceParseDiagnostic(message: "'\(field.bindings.first?.pattern.trimmedDescription ?? "")' is state of "
                    + "the model's own, which changes only through @Action methods of its own. If it holds a model, mark "
                    + "it @Owned or @Linked.", source: field)
            }
            return nil
        }
        // Passing `self` on or using an undeclared extension method could reach a member
        // without exposing the dependency to the holder's operation plan.
        try refuseHiddenSelf(in: kept, model: system)
        // `pendingDeliveries` and `isIdle` are for the claims. Own code that reads them is checked by Swift, like code
        // that reads a member, and an action reads neither: a step does not depend on what waits or on what can run.
        if let function = kept.first(where: { queries.observing.contains($0.decl.id) })?.decl.as(FunctionDeclSyntax.self) {
            throw SourceParseDiagnostic(message: "The action '\(function.name.text)' reads pendingDeliveries or isIdle. "
                + "They are for the model's claims: an action does not read them.", source: function.name)
        }
        // A linked member's door, `$chime`, is a use of the member too: an action that sends through it runs on the
        // whole model.
        let doors = Set(members.filter(\.isLinked).map { "$" + $0.handle })
        let handles = Set(members.map(\.handle)).union(Gate.systemObservations).union(doors)
        let carried = queries.pending.union(checked.heldQueryUsers)
        let users = try memberUsers(in: kept, handles: handles, receivers: receivers, checkedUsers: carried)
        // A held step may use a single owned value directly. The process plan
        // tracks its position while the authored step runs on the whole holder.
        // Reads of doors and copies here would bypass the network's dispatch.
        let outside = Set(members.filter { $0.isLinked || $0.isCopies }.map(\.handle)).union(Gate.systemObservations).union(doors)
        let unseen = outside.isEmpty ? [] : try memberUsers(in: kept, handles: outside, receivers: receivers).helpers
        // Awaiting a step that uses a member is not a use of the member: read the process without the steps.
        let isStep = { (item: MemberBlockItemSyntax) in
            item.decl.as(FunctionDeclSyntax.self).map { StructModelSyntax.attribute(named: "Step", in: $0.attributes) != nil } ?? false
        }
        let direct = try memberUsers(in: kept.filter { !isStep($0) }, handles: handles, receivers: receivers,
                                     checkedUsers: carried).helpers
        var memberSteps: [FunctionDeclSyntax] = []
        for function in functions where users.helpers.contains(function.id) {
            let name = function.name.text
            if StructModelSyntax.attribute(named: "Process", in: function.attributes) != nil {
                guard direct.contains(function.id) else { continue }
                throw SourceParseDiagnostic(message: "The process '\(name)' uses a member of '\(system.name.text)' in its "
                    + "own body. Call the member from a @Step that the process awaits.", source: function.name)
            }
            guard StructModelSyntax.attribute(named: "Step", in: function.attributes) != nil else { continue }
            if unseen.contains(function.id) {
                throw SourceParseDiagnostic(message: "The process step '\(name)' uses a linked member, a door or copies of "
                    + "'\(system.name.text)'. A process step reaches only single @Owned members yet: send from an @Action or "
                    + "an @Outputs method.", source: function.name)
            }
            let result = function.signature.returnClause?.type.trimmedDescription
            guard function.signature.parameterClause.parameters.isEmpty, result == nil || result == "Bool" else {
                throw SourceParseDiagnostic(message: "The process step '\(name)' uses a member of '\(system.name.text)', so it "
                    + "takes no parameters and returns nothing or a Bool, for now.", source: function.name)
            }
            memberSteps.append(function)
        }
        let requests = EffectRequests()
        for item in kept where item.decl.is(FunctionDeclSyntax.self) || item.decl.is(VariableDeclSyntax.self)
            || item.decl.is(InitializerDeclSyntax.self) {
            requests.walk(item)
        }
        // A handler runs as a step of the model's own: the effects it requests are the own part's too.
        handlers.forEach { requests.walk($0.declaration) }
        let names = actions.map(\.name.sourceIdentifierName)
        if let both = names.first(where: { requests.found.contains($0) }) {
            throw SourceParseDiagnostic(message: "'\(both)' names both an action and an effect of '\(system.name.text)'. "
                + "Rename one.", source: system.name)
        }
        // Process turns are references to the original methods. Keep the methods
        // intact so assertion sites and later input offsets remain in the author’s code.
        let whole = Set(memberSteps.map(\.id)).union(processes.map(\.id))
        let omitted = removed.subtracting(settings).union(users.helpers.subtracting(whole))
        // A handler can work entirely on members, with no fields or operations of its own.
        if !handlers.isEmpty, requests.found.isEmpty, actions.isEmpty, processes.isEmpty,
           settings.isEmpty, checked.header?.output == nil, !kept.contains(where: { Gate.StoredProperty($0) != nil }) { return nil }
        let reaching = Set(kept.filter { users.actions.contains($0.decl.id) }.compactMap {
            $0.decl.as(FunctionDeclSyntax.self)?.name.sourceIdentifierName
        })
        if let issue = checked.bodyErrors.first {
            throw SourceParseDiagnostic(message: issue.message, source: issue.node)
        }
        let stepNames = memberSteps.map(\.name.sourceIdentifierName)
        let layout = Set(system.memberBlock.members.enumerated().compactMap { index, item in
            omitted.contains(item.decl.id) ? nil : index
        })
        return System.Own(declaration: system, layout: layout, hasProcess: hasProcess,
                          actions: names,
                          ownedHandles: members.filter { !$0.isLinked }.map(\.handle), memberSteps: Set(stepNames),
                          checked: checked, memberActions: reaching, chooses: requests.chooses)
    }

    /// The own code that reads or calls a member, `phone`, `self.phone` or `\.phone`, itself or through another such
    /// helper. Role-dependent helpers and getters are outside the field layout.
    /// Every input runs on the complete authored value.
    private static func memberUsers(in kept: [MemberBlockItemSyntax], handles: Set<String>, receivers: Set<SyntaxIdentifier>,
                                    checkedUsers: Set<String> = []) throws
        -> (helpers: Set<SyntaxIdentifier>, actions: Set<SyntaxIdentifier>, idle: Set<SyntaxIdentifier>) {
        let code = kept.filter {
            !($0.decl.is(StructDeclSyntax.self) || $0.decl.is(EnumDeclSyntax.self)
                || $0.decl.is(ClassDeclSyntax.self) || $0.decl.is(ActorDeclSyntax.self))
        }
        // A queue read does not need a process attempt. Resolve both dependencies
        // over the same direct uses, including helpers reached through other helpers.
        let possible = handles.union(code.compactMap { helperName($0.decl) })
        let references = code.map { item in
            let use = MemberUse(handles: possible, receivers: receivers)
            use.walk(item)
            return (item.decl.id, helperName(item.decl), use.found)
        }
        var names = handles, users: Set<SyntaxIdentifier> = []
        var idleNames = handles.intersection(["isIdle"]), idle: Set<SyntaxIdentifier> = []
        var growing = true
        while growing {
            growing = false
            for (id, name, found) in references {
                if !idle.contains(id), let name, found.contains(where: { idleNames.contains($0.handle) }) {
                    idle.insert(id)
                    idleNames.insert(name)
                    growing = true
                }
                guard !users.contains(id) else { continue }
                if let name, checkedUsers.contains(name) {
                    users.insert(id)
                    names.insert(name)
                    growing = true
                    continue
                }
                guard let member = found.first(where: { names.contains($0.handle) }) else { continue }
                guard let name else {
                    throw SourceParseDiagnostic(message: "Only the model's own methods and computed properties use its "
                        + "member '\(member.handle)': its stored state and its initializers start without the members.",
                        source: member.site)
                }
                users.insert(id)
                names.insert(name)
                growing = true
            }
        }
        let actions = Set(code.compactMap { item -> SyntaxIdentifier? in
            guard users.contains(item.decl.id), let function = item.decl.as(FunctionDeclSyntax.self),
                  StructModelSyntax.attribute(named: "Action", in: function.attributes) != nil else { return nil }
            return item.decl.id
        })
        return (users.subtracting(actions), actions, idle)
    }

    /// Swift's free functions that own code may call without a qualifier.
    private static let globalFunctions: Set<String> = [
        "abs", "assert", "assertionFailure", "fatalError", "max", "min", "precondition", "preconditionFailure",
        "repeatElement", "stride", "swap", "type", "zip"
    ]

    /// Refuses own code of a model with members that uses `self` other than as `self.name`, or names a value or
    /// function the struct does not declare, its locals aside.
    private static func refuseHiddenSelf(in kept: [MemberBlockItemSyntax], model: StructDeclSyntax) throws {
        var declared = Gate.systemMembers
        for item in model.memberBlock.members {
            if let function = item.decl.as(FunctionDeclSyntax.self) { declared.insert(function.name.sourceIdentifierName) }
            if let variable = item.decl.as(VariableDeclSyntax.self) {
                for binding in variable.bindings {
                    if let name = binding.pattern.as(IdentifierPatternSyntax.self) {
                        declared.insert(name.identifier.sourceIdentifierName)
                    }
                }
            }
        }
        for item in kept where !(item.decl.is(StructDeclSyntax.self) || item.decl.is(EnumDeclSyntax.self)
            || item.decl.is(ClassDeclSyntax.self) || item.decl.is(ActorDeclSyntax.self)) {
            let locals = LocalNames()
            locals.walk(item)
            let use = HiddenSelf(known: declared.union(locals.names).union(globalFunctions))
            use.walk(item)
            if let site = use.selfValue {
                throw SourceParseDiagnostic(message: "'\(model.name.text)' holds members: its own code uses `self` only as "
                    + "`self.name`, so that every use of a member is seen. Pass the fields the code needs instead.",
                    source: site)
            }
            if let site = use.unknown {
                throw SourceParseDiagnostic(message: "'\(site.baseName.text)' is not declared in '\(model.name.text)'. A model "
                    + "that holds members calls and reads only what its own body declares, so that every use of a member "
                    + "is seen: move it into the struct, or qualify a helper as `Helpers.\(site.baseName.text)`.", source: site)
            }
        }
    }

    /// Every name a function, closure, binding or pattern introduces in the code it walks.
    private final class LocalNames: SyntaxVisitor {
        private(set) var names: Set<String> = []

        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
            names.insert(node.identifier.sourceIdentifierName)
            return .visitChildren
        }

        override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
            names.insert((node.secondName ?? node.firstName).sourceIdentifierName)
            return .visitChildren
        }

        override func visit(_ node: ClosureParameterSyntax) -> SyntaxVisitorContinueKind {
            names.insert((node.secondName ?? node.firstName).sourceIdentifierName)
            return .visitChildren
        }

        override func visit(_ node: ClosureShorthandParameterSyntax) -> SyntaxVisitorContinueKind {
            names.insert(node.name.sourceIdentifierName)
            return .visitChildren
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            names.insert(node.name.sourceIdentifierName)
            return .visitChildren
        }

        override func visit(_ node: ClosureCaptureSyntax) -> SyntaxVisitorContinueKind {
            names.insert(node.name.sourceIdentifierName)
            return .visitChildren
        }
    }

    /// The first `self` used as a value, and the first bare lower-case name that `known` lacks.
    private final class HiddenSelf: SyntaxVisitor {
        private let known: Set<String>
        private(set) var selfValue: Syntax?
        private(set) var unknown: DeclReferenceExprSyntax?

        init(known: Set<String>) {
            self.known = known
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            let access = node.parent?.as(MemberAccessExprSyntax.self)
            if node.parent?.is(KeyPathPropertyComponentSyntax.self) == true { return .visitChildren }
            if access?.declName.id == node.id { return .visitChildren }
            switch node.baseName.tokenKind {
            case .keyword(.self):
                if selfValue == nil, access?.base?.id != ExprSyntax(node).id { selfValue = Syntax(node) }
            case .identifier(let text):
                let name = node.baseName.sourceIdentifierName
                guard unknown == nil, !known.contains(name), let first = text.first, first != "$", first != "_",
                      first.isLowercase else { break }
                unknown = node
            default:
                break
            }
            return .visitChildren
        }
    }

    /// The name of a method or a computed property, which other own code calls or reads by it.
    private static func helperName(_ declaration: DeclSyntax) -> String? {
        if let function = declaration.as(FunctionDeclSyntax.self) { return function.name.sourceIdentifierName }
        guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.accessorBlock != nil else { return nil }
        return binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName
    }

    private static func isStoredInstance(_ variable: VariableDeclSyntax) -> Bool {
        !variable.modifiers.contains { $0.name.text == "static" || $0.name.text == "class" }
            && variable.bindings.contains { $0.accessorBlock == nil }
    }

    private final class PendingSelection: SyntaxVisitor {
        let header: Gate.ModelHeader
        var needsOwner = false

        init(_ header: Gate.ModelHeader) {
            self.header = header
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let callee = node.calledExpression.as(DeclReferenceExprSyntax.self),
               callee.baseName.text == "isEnabled", Gate.needsEnabledOwner(node, header: header) {
                needsOwner = true
                return .skipChildren
            }
            return .visitChildren
        }
    }

    /// The first reference in the code it walks to one of `handles`, a member or own code that uses one: `phone`,
    /// `self.phone` or `\.phone`.
    private final class MemberUse: SyntaxVisitor {
        private let handles: Set<String>
        private(set) var found: [(handle: String, site: Syntax)] = []

        private let receivers: Set<SyntaxIdentifier>

        init(handles: Set<String>, receivers: Set<SyntaxIdentifier> = []) {
            self.receivers = receivers
            self.handles = handles
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            let name = node.baseName.sourceIdentifierName
            guard handles.contains(name), !receivers.contains(node.baseName.id) else { return .visitChildren }
            if !Gate.systemObservations.contains(name),
               let access = node.parent?.as(MemberAccessExprSyntax.self), access.declName.id == node.id,
               access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind != .keyword(.self) {
                return .visitChildren
            }
            found.append((name, Syntax(node)))
            return .skipChildren
        }
    }

    /// The effects the code it walks requests, `outputs.name(...)`, by base name in the order first written.
    private final class EffectRequests: SyntaxVisitor {
        private(set) var found: [String] = []

        private(set) var chooses = false

        override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
            if node.macroName.text == "oneOf" { chooses = true }
            return .visitChildren
        }

        init() {
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            // The parser can already have expressed the macro as an ordinary call.
            if node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "#oneOf" { chooses = true }
            if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "outputs" {
                let name = member.declName.baseName.sourceIdentifierName
                if !found.contains(name) { found.append(name) }
            }
            return .visitChildren
        }
    }
}

extension WiredSystemSyntax.System.Own {
    /// The holder's processes in reading order, as the gate checked them.
    package var processes: [Model.Process] {
        (checked.header?.processes ?? []).compactMap { signature in
            checked.processes.first { $0.name.swift == signature.function.name.text }
        }
    }

    /// The operations each role's process turns call through an awaited request, by role.
    package var calledOperations: [String: Set<String>] {
        var calls: [String: Set<String>] = [:]
        for turn in processes.flatMap({ $0.plan?.turns ?? [] }) {
            if let call = turn.call { calls[call.role, default: []].insert(call.sourceOperation) }
        }
        return calls
    }

    /// The own part's stored state, by Swift name, in the order written: each stored `var` of its layout that holds no
    /// member.
    package var stateNames: [String] {
        declaration.memberBlock.members.enumerated().compactMap { index, item in
            guard layout.contains(index), let property = Gate.StoredProperty(item), !property.setting, !property.isMember else {
                return nil
            }
            return property.name
        }
    }

    /// Whether a state where the own part can take no step is a deadlock. A part with neither an `@Action` of its own
    /// nor a process turn is checked on its starting states.
    package var checksDeadlock: Bool {
        processes.contains { $0.plan?.turns.isEmpty == false }
            || declaration.memberBlock.members.enumerated().contains { index, item in
                layout.contains(index) && item.decl.as(FunctionDeclSyntax.self).map {
                    StructModelSyntax.attribute(named: "Action", in: $0.attributes) != nil
                } == true
            }
    }
}
