import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLA
import enum SwiftTLAGateCore.Gate

/// Reads the members, the `@Outputs` methods, the claims and the own part of a model with members.
///
/// Its members are the stored properties marked `@Owned` or `@Linked`: models declared anywhere, named by their types.
/// Each member's outputs go to one `@Outputs(of:)` method. Everything else the struct declares (stored state,
/// `@Action` methods, helpers, its own `@Outputs` enum) is its own part, one more box of the model, with
/// the role `self`. The own part is compiled as a model of its own, from the struct with the members, the methods and
/// the claims blanked out (`Own.view`). Own code that reads or calls a member is left out of that model too; Swift
/// checks it, and the model's step of an own action runs the author's method on the whole struct. The reader reads
/// only the model's own syntax. What a member declares reaches the model through the member's generated types.
package enum WiredSystemSyntax {
    package struct System {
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
            /// For a `@Linked` member, the number of messages each of its two queues holds: its inbox (what the model
            /// sends through the door) and its outbox (its outputs on their way to the `@Outputs` method). The
            /// `@Linked(capacity:)` literal, or 1. An `@Owned` member has no queue: 1, unused.
            package let capacity: Int
            /// Whether the member is a dictionary of copies of the model, `[MemberID<Device>: Device]`, keyed by ids
            /// the app makes.
            package var isCopies = false
            package var requiresLink = false
            package var initializedInInit = false
            /// The holder receives this value through its initializer.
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
            package let value: ConfigurationValue

            /// The argument in Swift, `label: value`, reading a system field from `configuration`.
            package func swift(reading configuration: String, fields: Set<String> = []) -> String {
                let swiftValue = switch value {
                case .field(let field): "\(configuration).`\(field)`"
                case .literal(let literal): literal
                case .projected(let expression): Gate.settingValue(expression, fields: fields, reading: configuration)
                }
                return "\(label): \(swiftValue)"
            }
        }

        package enum ConfigurationValue {
            /// One of the system's own configuration fields.
            case field(String)
            /// A literal, as written.
            case literal(String)
            /// A supplied child constructor or one of its companion setting expressions.
            case projected(ExprSyntax)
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
            /// A claim per id returns a `TotalMap`, and each of its Bools is a leaf.
            case marked(word: String, source: String?, perId: Bool)
            case refinement(target: String, behavior: ModelBehavior, roles: [String: String], formalName: String)
        }

        package struct Claim {
            package let kind: ClaimKind
            package let name: String
            package let formalName: String
            package let declaration: VariableDeclSyntax
            package var observesSystem = false
            /// Nil when the attached expansion has no checked dependency row for this getter.
            package var needsOwnerProbe: Bool?
        }

        /// The holder's transition predicates compare complete values, including the members.
        package struct ActionConstraint {
            package let check: Gate.CheckingDeclaration
            package let declaration: FunctionDeclSyntax
            package var observesSystem = false
        }

        /// The model's own state, actions and effects: the box `self`.
        package struct Own {
            /// The struct with its members, its @Outputs methods and its claims blanked out. Every source offset is the
            /// author's, so a diagnostic of the own part points at the authored code.
            package let view: StructDeclSyntax
            /// The own machine reads the enclosing settings on every turn and in every input domain.
            package let carriesConfiguration: Bool
            /// The own part has a `@Process`: its machine's actions include the process turns.
            package let hasProcess: Bool
            /// The `@Action` methods, by Swift name, in the order written. Each is an input of the model.
            package let actions: [String]
            /// The argument label of each parameter of each action in `actions`, `nil` for `_`.
            package let actionLabels: [[String?]]
            /// The effects the own part requests (`outputs.name(...)`), in the order first written. Each leaves the
            /// model under its own name.
            package let outputs: [String]
            /// The own process's `@Step` methods that call or read an `@Owned` member. The own part's machine keeps each
            /// with an empty body; the step runs in place on the whole struct.
            package var memberSteps: [String] = []
            /// Complete owner facts for dispatch and formal names, and the same facts
            /// indexed by the declarations retained for native storage.
            package let checked: Gate.DeclarationResult
            package let storage: Gate.DeclarationResult
            /// The actions that reach a member. `view` empties their bodies, so it reads them as choosing nothing, but
            /// the member, a helper or an `@Outputs(of:)` method they reach may make a choice (`#oneOf`).
            package var memberActions: Set<String> = []
            /// Choices in actions, helpers and handlers before the own view blanks them.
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
        /// One passthrough of the box `self` for each own action and output: the model's inputs and outputs.
        package let passthroughs: [Passthrough]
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
            guard case .constraint = claim.kind else { return false }
            if let resolved = claim.needsOwnerProbe { return resolved }
            guard holdsOnlyOwned, let own else { return false }
            return !own.actions.isEmpty || own.hasProcess
        }

        package var enabledMembers: [Gate.EnabledSite] = []
        package var needsEnabledReceipt = false
        package let own: Own?
        package var loadsWholeSystem: Bool { !configuration.isEmpty && own?.hasProcess != true }
        /// One decision for direct startup, typed dispatch and generated conformance.
        /// A wrapper with no state or actions of its own still takes all of its children's turns.
        package var holdsOnlyOwned: Bool {
            requirements.isEmpty && sendSites.isEmpty && !members.isEmpty
                && members.allSatisfy { !$0.isLinked && !$0.requiresLink }
        }
        /// Whether the model is one model of the one model protocol as a holder of linked members: every member is a
        /// `@Linked` model, or a dictionary of `@Linked` copies, with an `@Outputs(of:)` method, or a link its holder
        /// gives it, the model has no
        /// configuration, and each step is the author's method on the struct (`SwiftBackend.linkedHolderSource`).
        package var holdsOnlyLinked: Bool {
            own != nil && configuration.isEmpty && !(members.isEmpty && requirements.isEmpty)
                && members.allSatisfy { member in
                    // A linked member, or dictionary of linked copies, needs a method for what it says; an owned member
                    // lives inside it and needs no link of its own.
                    !member.requiresLink && (member.isLinked
                        ? handlers.contains { $0.memberHandle == member.handle }
                        : !member.isCopies)
                }
                // An owned member sends on a link the model gives it under its own name for it: each name stands for
                // one of the model's links.
                && ownedLinksAreUnambiguous
                // A model of only owned members, with no link of its own, is one already (`holdsOnlyOwned`).
                && !holdsOnlyOwned
                && requirements.allSatisfy { $0.isLinked && !$0.isCopies }
                // Its process's turns run on its own machine loaded from the struct.
                && (own?.hasProcess != true || own.map {
                    $0.checked.processes.count == 1 && $0.checked.processes.first?.family == nil
                        && $0.checked.loadsFromStruct && !WiredSystemSyntax.declaresProcedures($0.view)
                } == true)
        }
        /// Each name an owned member sends on, from a link the model gives it, stands for one link of the model: a send
        /// is known by the name alone (`_LinkedHolding.Sent.role`).
        var ownedLinksAreUnambiguous: Bool {
            var targets: [String: String] = Dictionary(uniqueKeysWithValues: (members + requirements).filter(\.isLinked)
                .map { ($0.handle, $0.handle) })
            for member in members where !member.isLinked {
                for link in member.bindings {
                    if let known = targets[link.label], known != link.target { return false }
                    targets[link.label] = link.target
                }
            }
            return true
        }
        /// The system's own configuration fields, in the order written. Its members' Configurations are built from them.
        package let configuration: [ConfigurationField]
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

    /// An own action or output of the model: an input or an output of the model under its own name. Its `memberHandle`
    /// is `ownRole`.
    package struct Passthrough {
        package let memberHandle: String
        /// The own action or effect.
        package let name: String
        /// The name of the system's action or effect: `name`.
        package let publicName: String
        /// The own action or effect it stands for.
        package let source: Syntax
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
        _ variable: VariableDeclSyntax, index: Int, header: Gate.ModelHeader
    ) throws -> System.Claim? {
        if let projection = header.refinements[index] {
            guard projection.bind(to: variable) != nil else { throw ModelMacroError.invalidHost }
            var roles: [String: String] = [:]
            for field in projection.fields {
                if let source = field.member { roles[field.label] = String(source.drop(while: { $0 == "$" })) }
            }
            let kind = System.ClaimKind.refinement(target: projection.target, behavior: projection.modelBehavior,
                roles: roles, formalName: projection.formalName)
            return .init(kind: kind, name: projection.name.unescapedSwift, formalName: projection.formalName,
                declaration: variable)
        }
        guard let check = header.checks[index] else { return nil }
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
            if case .fromState = result {
                throw SourceParseDiagnostic(message: "In a model with members, a claim per id asks about the same ids in every "
                    + "state: return `TotalMap<Customer, Bool>` and write `TotalMap { customer in condition }`.", source: variable)
            }
            kind = .marked(word: word, source: check.source?.baseName.text, perId: result != nil)
        }
        // A Bool getter may bind locals. The gate checks its complete body and the machine calls it by name.
        guard let body = variable.bindings.first?.accessorBlock?.getterBody, !body.isEmpty else {
            throw SourceParseDiagnostic(message: check.role.propertyForm, source: variable)
        }
        if case .temporal = kind, ParserSession.singleExpression(in: body) == nil {
            throw SourceParseDiagnostic(message: "Write the claim as one expression over the model's state.", source: variable)
        }
        if case .marked(_, _, perId: true) = kind {
            guard let map = ParserSession.singleExpression(in: body), Gate.PerIdClaim(totalMap: map) != nil else {
                throw SourceParseDiagnostic(message: Gate.PerIdClaim.form, source: body)
            }
        }
        if check.readsPrevious && check.role != .invariant {
            throw SourceParseDiagnostic(message: Gate.previousOnlyInChecks, source: variable)
        }
        let name = check.name.unescapedSwift
        return .init(kind: kind, name: name, formalName: check.name.tla ?? name, declaration: variable)
    }

    /// The names `@TLAModel` declares in a system. A member's type with one of them would be hidden by it.
    private static let generatedNames: Set<String> = [
        "Action", "Property", "Model", "Machine", "Interleaving", "_SwiftTLASystem", "SystemActions", "OwnMachine", "Delivery",
        "Configuration"
    ]

    /// The read-only properties `@TLAModel` gives a model with members for its claims: the messages waiting on its own
    /// wires, and whether it is idle.
    package static let observedNames: Set<String> = ["pendingDeliveries", "isIdle"]

    /// The names of the checks every system with wires has.
    package static let builtInCheckNames: Set<String> = [SystemFormalNames.overfillCheckName,
                                                         SystemFormalNames.unacceptedCheckName]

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
    package static func read(_ declaration: some DeclGroupSyntax, checked: Gate.DeclarationResult? = nil,
                             storage: Gate.DeclarationResult? = nil) throws -> System? {
        guard checked?.header?.isSystem ?? Gate.hasMembers(declaration) else { return nil }
        guard let system = declaration.as(StructDeclSyntax.self) else {
            throw SourceParseDiagnostic(message: "Declare a system as a struct holding its models.", source: declaration)
        }
        // The stored properties and the claims. Everything else is the own part's.
        var stored: [(variable: VariableDeclSyntax, binding: PatternBindingSyntax, name: String)] = []
        var marked: [MemberSite] = []
        let queried = checked?.queriedSites ?? []
        let dependencies = (checked?.resolvedOwner ?? checked?.model)?.claimDependencies
        var claims: [System.Claim] = []
        var actionConstraints: [System.ActionConstraint] = []
        let header: Gate.ModelHeader
        if let checked {
            guard let result = checked.header else {
                if let issue = checked.diagnostics.first {
                    throw SourceParseDiagnostic(message: issue.message, source: issue.node)
                }
                throw ModelMacroError.invalidHost
            }
            header = result
        } else {
            do { header = try Gate.modelHeader(system) } catch {
                throw SourceParseDiagnostic(message: error.message, source: error.source)
            }
        }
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
            if var claim = try systemClaim(variable, index: index, header: header) {
                if case .constraint = claim.kind, let checked, let id = checked.claimIndices[index],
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
        let members = try marked.map {
            try member($0.variable, binding: $0.binding, name: $0.name, role: $0.role,
                copiesOf: header.copyType(of: $0.name), in: system, built: built.members[$0.name], supplied: $0.supplied)
        }
        // A template has Swift storage and typed accessors. No member call,
        // service route, claim dependency or continuation is resolved here.
        if header.parameters.isTemplate, checked?.model == nil {
            guard members.allSatisfy({ !$0.isLinked && !$0.isCopies }) else {
                throw SourceParseDiagnostic(message: "Supply single @Owned members to a generic holder.", source: system.name)
            }
            return System(members: members, requirements: [], handlers: handlers, sendSites: [:],
                sentOperations: [:], passthroughs: [], header: header, claims: claims, actionConstraints: actionConstraints,
                own: nil, configuration: configuration.map(\.field))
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
            .filter { ModelSourceCompiler.modelAttribute(in: $0) != nil }.map { Syntax($0).id }
        let claimIDs = Set(claims.map { $0.declaration.id } + actionConstraints.map { $0.declaration.id })
        let removed = claimIDs.union(members.map(\.site.id)
            + models + configuration.map(\.site) + (built.initializer.map { [$0.id] } ?? [])
            + handlers.map { Syntax($0.declaration).id })
        // A handler is own code: it may not call or read a linked member either.
        let receivers = checked.map { Set($0.receivers.keys) } ?? Gate.processReceivers(in: system)
        let sendSites = try checkLinkedReachedByFrontDoor(system, peers: Set(members.filter(\.isLinked).map(\.handle)), handlers: handlers,
            removed: removed.subtracting(claimIDs).subtracting(handlers.map { $0.declaration.id }), receivers: receivers)
        // Include claims in the same transitive dependency analysis as the
        // actions. A field-only getter must not evaluate an unrelated turn.
        // SyntaxCollection.filter reparents the declarations. Keep the original IDs for both lookups below.
        let code = Array(system.memberBlock.members).filter { !removed.contains($0.decl.id) || claimIDs.contains($0.decl.id) }
        let observationUsers = try memberUsers(in: code, handles: observedNames, receivers: receivers)
        for index in claims.indices {
            claims[index].observesSystem = observationUsers.helpers.contains(claims[index].declaration.id)
        }
        for index in actionConstraints.indices {
            actionConstraints[index].observesSystem = observationUsers.helpers.contains(actionConstraints[index].declaration.id)
        }
        // An attached expansion can lack a sibling body. Route its callers to
        // the owner just like other member users, including through helpers.
        // Only the gate's checked target can bind or reject the requested turn.
        var pending: Set<String> = []
        if checked?.model == nil && checked?.resolvedOwner == nil && members.contains(where: { !$0.isLinked }) {
            for item in code {
                guard let name = helperName(item.decl) else { continue }
                let use = PendingSelection(header)
                use.walk(item)
                if use.needsOwner { pending.insert(name) }
            }
        }
        let own = try ownPart(of: system, members: members, removed: removed, handlers: handlers,
                              checked: checked, storage: storage,
                              queries: (pending, observationUsers.actions),
                              receivers: receivers, settings: Set(configuration.map(\.site)))
        guard !members.isEmpty else {
            throw SourceParseDiagnostic(message: shapeMessage, source: system.name)
        }
        // The own actions and outputs are the model's inputs and outputs, under their own names.
        let ownLines = ownPassthroughs(own, in: system)
        return System(members: instances, requirements: requirements, handlers: handlers, sendSites: sendSites.sites,
            sentOperations: sendSites.operations,
            passthroughs: ownLines, header: header, claims: claims, actionConstraints: actionConstraints,
            queriesOwnTurn: queried.contains { $0.site.path.isEmpty },
            enabledMembers: queried.filter { !$0.site.path.isEmpty }, needsEnabledReceipt: !pending.isEmpty, own: own,
            configuration: configuration.map(\.field))
    }

    /// The case of a system's `Action` that holds the member's action that the passthrough `publicName` passes through.
    package static func inputCaseName(_ publicName: String) -> String { "_input_" + publicName }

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
                         isLinked: false, capacity: 1, supplied: true)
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
                         isLinked: true, capacity: 1, requiresLink: true)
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
            return .init(label: label, value: configurationValue(argument.expression))
        }
        let configuration = settings.isEmpty ? nil : settings
        if let root = typeName.split(separator: ".").first, generatedNames.contains(String(root)) {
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
            isLinked: role.isLinked, capacity: role.capacity,
            initializedInInit: built != nil, bindings: links)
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
        if let root = model.split(separator: ".").first, generatedNames.contains(String(root)) {
            throw SourceParseDiagnostic(message: "Rename the model '\(model)': a system declares its own '\(root)'.",
                source: variable)
        }
        var member = System.Member(handle: name, typeName: model, site: Syntax(variable), configuration: nil,
            isLinked: role.isLinked, capacity: role.capacity)
        member.isCopies = true
        return member
    }

    /// The value of one argument a member is built with: a configuration field of the system (`count`, `self.count`,
    /// or the init's parameter of that name), or a literal.
    private static func configurationValue(_ expression: ExprSyntax) -> System.ConfigurationValue {
        if let name = expression.as(DeclReferenceExprSyntax.self), name.argumentNames == nil {
            return .field(name.baseName.sourceIdentifierName)
        }
        if let access = expression.as(MemberAccessExprSyntax.self), access.base?.as(DeclReferenceExprSyntax.self)?
            .baseName.tokenKind == .keyword(.self) {
            return .field(access.declName.baseName.sourceIdentifierName)
        }
        if isLiteral(expression) { return .literal(expression.trimmedDescription) }
        return .projected(expression)
    }

    private static func isLiteral(_ expression: ExprSyntax) -> Bool {
        if expression.is(IntegerLiteralExprSyntax.self) || expression.is(BooleanLiteralExprSyntax.self) { return true }
        if let text = expression.as(StringLiteralExprSyntax.self) {
            return text.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
        }
        if let negative = expression.as(PrefixOperatorExprSyntax.self), negative.operator.text == "-" {
            return negative.expression.is(IntegerLiteralExprSyntax.self)
        }
        if let array = expression.as(ArrayExprSyntax.self) {
            return array.elements.allSatisfy { isLiteral($0.expression) }
        }
        return false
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

    /// The own part of `system`: the struct with `removed` (its members, its @Outputs methods and its claims) blanked
    /// out, its actions and the effects it requests. Nil when nothing is left but helpers and types.
    private static func ownPart(of system: StructDeclSyntax, members: [System.Member], removed: Set<SyntaxIdentifier>,
                                handlers: [Handler], checked: Gate.DeclarationResult?, storage: Gate.DeclarationResult?,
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
        // The own part runs on a struct whose members are at their starts, so own code reaches a member only by name,
        // where the checks above see it. Code that passes `self` on, or calls or reads a name the struct does not
        // declare (an extension's method), could reach a member unseen.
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
        let handles = Set(members.map(\.handle)).union(observedNames).union(doors)
        let carried = queries.pending.union(checked?.heldQueryUsers ?? [])
        let users = try memberUsers(in: kept, handles: handles, receivers: receivers, checkedUsers: carried)
        // A `@Step` of the own process may call and read the model's single `@Owned` members: it runs in place on the
        // whole struct (`SwiftBackend.inPlaceStepSource`, box 0), so the own part's machine keeps the step with an empty
        // body, for its place in the process only. A process body, or a step that uses a linked member, a door or
        // copies, would run on the own part's machine, which holds none of them: refuse it here rather than generate
        // a process without it.
        let outside = Set(members.filter { $0.isLinked || $0.isCopies }.map(\.handle)).union(observedNames).union(doors)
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
        let labels = actions.map { action in
            action.signature.parameterClause.parameters.map { $0.firstName.tokenKind == .wildcard ? nil : $0.firstName.text }
        }
        let stepIDs = Set(memberSteps.map(\.id))
        // The process stays whole: it only awaits those steps.
        let whole = stepIDs.union(processes.map(\.id))
        let omitted = removed.subtracting(settings).union(users.helpers.subtracting(whole))
        let view = try blanked(system, removing: omitted, emptying: users.actions.union(stepIDs))
        // A handler can work entirely on the members. It runs on the whole struct and needs no empty machine.
        if !handlers.isEmpty, requests.found.isEmpty, !Gate.isStructModel(view) { return nil }
        let reaching = Set(kept.filter { users.actions.contains($0.decl.id) }.compactMap {
            $0.decl.as(FunctionDeclSyntax.self)?.name.sourceIdentifierName
        })
        let owner: Gate.DeclarationResult
        let layout: Gate.DeclarationResult
        if let checked, checked.model != nil {
            owner = checked
            if let storage {
                layout = storage
            } else {
                let keptIndices = system.memberBlock.members.enumerated().compactMap { index, item in
                    omitted.contains(item.decl.id) ? nil : index
                }
                do { layout = try checked.nativeSurface(of: system, keeping: keptIndices, in: view) } catch {
                    throw SourceParseDiagnostic(message: error.message, source: error.source)
                }
            }
        } else {
            // An attached macro sees just this declaration. A sibling's unresolved type
            // cannot authorize member operations or discharge their domain obligations.
            owner = standaloneStorage(view: view, members: members, processes: processes)
            layout = checked?.attachedTurns(in: owner, memberSteps: memberSteps.map(\.name.sourceIdentifierName)) ?? owner
        }
        return System.Own(view: view, carriesConfiguration: !settings.isEmpty, hasProcess: hasProcess,
                          actions: names, actionLabels: labels, outputs: requests.found,
                          memberSteps: memberSteps.map(\.name.sourceIdentifierName),
                          checked: owner, storage: layout, memberActions: reaching, chooses: requests.chooses)
    }

    /// Swift supplies no sibling bodies to the attached macro. Only its local process
    /// signature may need an awaited link supplied by the enclosing model.
    private static func standaloneStorage(
        view: StructDeclSyntax, members: [System.Member], processes: [FunctionDeclSyntax]
    ) -> Gate.DeclarationResult {
        let awaited = Set(processes.flatMap { Gate.linkedAwaits(in: $0).compactMap { $0.receiver?.text } })
        // A constructor belongs to the enclosing initializer. Keep only the
        // receiver types here: adding @Linked properties would make this view a
        // second system requiring a second init for the same configuration.
        var links: [String: TypeSyntax] = [:]
        for member in members where member.isLinked && !member.isCopies && awaited.contains(member.handle) {
            links[member.handle] = TypeSyntax(stringLiteral: member.typeName)
        }
        return Gate.check(ownPart: view, awaiting: links)
    }

    /// The own code that reads or calls a member, `phone`, `self.phone` or `\.phone`, itself or through another such
    /// helper: the helpers and computed properties, which the own part's model leaves out, and the actions, whose
    /// bodies it leaves empty. Swift checks that code; the model's step of an own action runs it on the whole struct.
    /// Stored state and initializers start without the members.
    private static func memberUsers(in kept: [MemberBlockItemSyntax], handles: Set<String>, receivers: Set<SyntaxIdentifier>,
                                    checkedUsers: Set<String> = []) throws
        -> (helpers: Set<SyntaxIdentifier>, actions: Set<SyntaxIdentifier>) {
        let code = kept.filter {
            !($0.decl.is(StructDeclSyntax.self) || $0.decl.is(EnumDeclSyntax.self)
                || $0.decl.is(ClassDeclSyntax.self) || $0.decl.is(ActorDeclSyntax.self))
        }
        var names = handles, users: Set<SyntaxIdentifier> = [], growing = true
        while growing {
            growing = false
            for item in code where !users.contains(item.decl.id) {
                let use = MemberUse(handles: names, receivers: receivers)
                use.walk(item)
                if let name = helperName(item.decl), checkedUsers.contains(name) {
                    users.insert(item.decl.id)
                    names.insert(name)
                    growing = true
                    continue
                }
                guard let found = use.found else { continue }
                guard let name = helperName(item.decl) else {
                    throw SourceParseDiagnostic(message: "Only the model's own methods and computed properties use its "
                        + "member '\(found.handle)': its stored state and its initializers start without the members.",
                        source: found.site)
                }
                users.insert(item.decl.id)
                names.insert(name)
                growing = true
            }
        }
        let actions = Set(code.compactMap { item -> SyntaxIdentifier? in
            guard users.contains(item.decl.id), let function = item.decl.as(FunctionDeclSyntax.self),
                  StructModelSyntax.attribute(named: "Action", in: function.attributes) != nil else { return nil }
            return item.decl.id
        })
        return (users.subtracting(actions), actions)
    }

    /// Swift's free functions that own code may call without a qualifier.
    private static let globalFunctions: Set<String> = [
        "abs", "assert", "assertionFailure", "fatalError", "max", "min", "precondition", "preconditionFailure",
        "repeatElement", "stride", "swap", "type", "zip"
    ]

    /// Refuses own code of a model with members that uses `self` other than as `self.name`, or names a value or
    /// function the struct does not declare, its locals aside.
    private static func refuseHiddenSelf(in kept: [MemberBlockItemSyntax], model: StructDeclSyntax) throws {
        var declared = generatedNames.union(observedNames).union(["outputs", "position", "positions", "isEnabled"])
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

    /// The own actions and outputs, as passthroughs of the box `self` under their own names.
    private static func ownPassthroughs(_ own: System.Own?, in system: StructDeclSyntax) -> [Passthrough] {
        guard let own else { return [] }
        return (own.actions + own.outputs).map {
            Passthrough(memberHandle: ownRole, name: $0, publicName: $0, source: Syntax(system.name))
        }
    }

    private static func isStoredInstance(_ variable: VariableDeclSyntax) -> Bool {
        !variable.modifiers.contains { $0.name.text == "static" || $0.name.text == "class" }
            && variable.bindings.contains { $0.accessorBlock == nil }
    }

    /// `declaration` with the members `removed`, and the bodies of the methods `emptied`, replaced by blank space of
    /// the same bytes and lines.
    private static func blanked(_ declaration: StructDeclSyntax, removing removed: Set<SyntaxIdentifier>,
                                emptying emptied: Set<SyntaxIdentifier> = []) throws -> StructDeclSyntax {
        // The rewriter reads a copy of the tree, so it finds the members by where they start.
        func starts(_ members: Set<SyntaxIdentifier>) -> Set<AbsolutePosition> {
            Set(declaration.memberBlock.members.compactMap { members.contains($0.decl.id) ? $0.position : nil })
        }
        let root = Blanking(removed: starts(removed), emptied: starts(emptied)).rewrite(declaration.root)
        let start = declaration.positionAfterSkippingLeadingTrivia
        var node = root.token(at: start).map(Syntax.init)
        while let current = node {
            if let view = current.as(StructDeclSyntax.self), view.positionAfterSkippingLeadingTrivia == start { return view }
            node = current.parent
        }
        throw SourceParseDiagnostic(message: "Cannot read the model's own part.", source: declaration.name)
    }

    private final class Blanking: SyntaxRewriter {
        private let removed: Set<AbsolutePosition>
        private let emptied: Set<AbsolutePosition>

        init(removed: Set<AbsolutePosition>, emptied: Set<AbsolutePosition>) {
            self.removed = removed
            self.emptied = emptied
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: MemberBlockSyntax) -> MemberBlockSyntax {
            guard node.members.contains(where: { removed.contains($0.position) || emptied.contains($0.position) }) else {
                return super.visit(node)
            }
            var pending = Trivia(), items: [MemberBlockItemSyntax] = []
            for item in node.members {
                if removed.contains(item.position) {
                    pending += Self.blank(item.description)
                    continue
                }
                var kept = item
                if emptied.contains(item.position), var function = item.decl.as(FunctionDeclSyntax.self),
                   var body = function.body {
                    body.rightBrace.leadingTrivia = Self.blank(body.statements.description) + body.rightBrace.leadingTrivia
                    // A step that answers the process keeps an answer: the machine's own copy of it is never taken.
                    body.statements = function.signature.returnClause?.type.trimmedDescription == "Bool" ? ["return false"] : []
                    function.body = body
                    kept.decl = DeclSyntax(function)
                }
                kept.leadingTrivia = pending + kept.leadingTrivia
                pending = Trivia()
                items.append(kept)
            }
            var block = node.with(\.members, MemberBlockItemListSyntax(items))
            block.rightBrace.leadingTrivia = pending + block.rightBrace.leadingTrivia
            return block
        }

        /// Blank space that takes the same bytes and the same lines as `text`.
        private static func blank(_ text: String) -> Trivia {
            Trivia(pieces: text.utf8.map { byte in
                switch byte {
                case UInt8(ascii: "\n"): .newlines(1)
                case UInt8(ascii: "\r"): .carriageReturns(1)
                default: .spaces(1)
                }
            })
        }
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
        private(set) var found: (handle: String, site: Syntax)?

        private let receivers: Set<SyntaxIdentifier>

        init(handles: Set<String>, receivers: Set<SyntaxIdentifier> = []) {
            self.receivers = receivers
            self.handles = handles
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            let name = node.baseName.sourceIdentifierName
            guard found == nil, handles.contains(name), !receivers.contains(node.baseName.id) else { return .visitChildren }
            if !observedNames.contains(name),
               let access = node.parent?.as(MemberAccessExprSyntax.self), access.declName.id == node.id,
               access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind != .keyword(.self) {
                return .visitChildren
            }
            found = (name, Syntax(node))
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

extension WiredSystemSyntax {
    /// Linked holders continue to use their existing procedure dispatch until their transport moves.
    package static func declaresProcedures(_ model: some DeclGroupSyntax) -> Bool {
        model.memberBlock.members.contains { item in
            guard let function = item.decl.as(FunctionDeclSyntax.self),
                  function.signature.effectSpecifiers?.asyncSpecifier != nil else { return false }
            return !function.attributes.contains { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "Process" }
        }
    }
}

extension WiredSystemSyntax {
    /// The formal name of the position of the model's one process, as the gate and the export name it.
    package static func positionName(of model: StructDeclSyntax) -> String? {
        guard let formal = Gate.check(declaration: model).model, let process = formal.processes.first else { return nil }
        let field = formal.fields[process.position.index].name
        return field.tla ?? field.unescapedSwift
    }
}
