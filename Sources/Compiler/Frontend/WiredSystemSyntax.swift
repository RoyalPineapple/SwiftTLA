import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLA
import enum SwiftTLAGateCore.Gate

/// Reads the members, the `@Outputs` methods, the claims and the own part of a model with members.
///
/// Its members are the stored properties marked `@Owned` or `@Linked`: models declared anywhere, named by their types.
/// Each member's outputs go to one `@Outputs(of:)` method. Everything else the struct declares (stored state,
/// `@Action` methods, helpers, the effects in `@TLAModel(outputs:)`) is its own part, one more box of the model, with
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
        }

        package enum ConfigurationValue {
            /// One of the system's own configuration fields.
            case field(String)
            /// A literal, as written.
            case literal(String)
        }

        /// One of the system's own configuration fields: a stored `let` without a value.
        package struct ConfigurationField {
            package let name: String
            package let type: String
        }

        package enum ClaimKind {
            case invariant, reachable, temporal
            case refinement(target: String, behavior: ModelBehavior, roles: [String: String], formalName: String)
        }

        package struct Claim {
            package let kind: ClaimKind
            package let name: String
            package let formalName: String
            package let body: ExprSyntax
            package let declaration: VariableDeclSyntax
        }

        /// The model's own state, actions and effects: the box `self`.
        package struct Own {
            /// The struct with its members, its @Outputs methods and its claims blanked out. Every source offset is the
            /// author's, so a diagnostic of the own part points at the authored code.
            package let view: StructDeclSyntax
            /// The process runs on its own machine, so it needs the enclosing settings on every turn.
            package let carriesConfiguration: Bool
            /// The `@Action` methods, by Swift name, in the order written. Each is an input of the model.
            package let actions: [String]
            /// The argument label of each parameter of each action in `actions`, `nil` for `_`.
            package let actionLabels: [[String?]]
            /// The effects the own part requests (`outputs.name(...)`), in the order first written. Each leaves the
            /// model under its own name.
            package let outputs: [String]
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
        package let claims: [Claim]
        package let own: Own?
        package var loadsWholeSystem: Bool { !configuration.isEmpty && own?.carriesConfiguration != true }
        /// The system's own configuration fields, in the order written. Its members' Configurations are built from them.
        package let configuration: [ConfigurationField]
    }

    /// The role of the model's own part, as a box of its system: `self`.
    package static let ownRole = "self"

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
        package var dropped: [String] { WiredSystemSyntax.droppedOutputs(of: declaration) }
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

    /// Whether `variable` is marked as a member, `@Owned` or `@Linked`. Both marks on one property are refused.
    private static func memberMark(_ variable: VariableDeclSyntax) throws -> Bool {
        let child = StructModelSyntax.attribute(named: "Owned", in: variable.attributes)
        let peer = StructModelSyntax.attribute(named: "Linked", in: variable.attributes)
        if child != nil, let peer {
            throw SourceParseDiagnostic(message: "A member is @Owned or @Linked, not both.", source: peer)
        }
        return child != nil || peer != nil
    }

    package static func isLinked(_ variable: VariableDeclSyntax) -> Bool {
        StructModelSyntax.attribute(named: "Linked", in: variable.attributes) != nil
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
            if let function = item.decl.as(FunctionDeclSyntax.self), isHandler(function) {
                function.body.map { finder.walk($0) }
            } else {
                finder.walk(item.decl)
            }
            if let function = item.decl.as(FunctionDeclSyntax.self) {
                let origin = handlers.first { $0.declaration.id == function.id }?.memberHandle ?? ownRole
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

    /// Whether `declaration` is a model with members: it marks a member `@Owned` or `@Linked`, or has an `@Outputs`
    /// method.
    package static func recognizes(_ declaration: some DeclGroupSyntax) -> Bool {
        declaration.memberBlock.members.contains {
            $0.decl.as(VariableDeclSyntax.self).map(isMarkedMember) == true
                || $0.decl.as(FunctionDeclSyntax.self).map(isHandler) == true
        }
    }

    /// Whether `variable` carries `@Owned` or `@Linked`: a model holding one has members.
    package static func isMarkedMember(_ variable: VariableDeclSyntax) -> Bool {
        StructModelSyntax.attribute(named: "Owned", in: variable.attributes) != nil || isLinked(variable)
    }

    package static func isHandler(_ function: FunctionDeclSyntax) -> Bool {
        StructModelSyntax.attribute(named: "Outputs", in: function.attributes) != nil
    }

    /// The `@Outputs(of: \.member)` methods of `system`, each with the member it takes the outputs of.
    private static func handlers(of system: StructDeclSyntax, members: [System.Member], qualifiers: Set<String>) throws
        -> [Handler] {
        var handled: Set<String> = []
        return try system.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter(isHandler).map { function in
            let form = "@Outputs(of: \\.member) mutating func name(_ output: Member.Output)"
            guard let attribute = StructModelSyntax.attribute(named: "Outputs", in: function.attributes),
                  case .argumentList(let arguments)? = attribute.arguments, arguments.count == 1,
                  let argument = arguments.first, argument.label?.text == "of" else {
                throw SourceParseDiagnostic(message: "Write a handler as \(form). A linked member's capacity is on "
                    + "its mark: @Linked(capacity: 2).", source: function.attributes)
            }
            // An owned member is named by its property, a linked one by its door: Swift locks a linked property.
            guard let path = keyPathMember(argument.expression, qualifiers: qualifiers),
                  let member = members.first(where: { $0.handle == (path.hasPrefix("$") ? String(path.dropFirst()) : path) })
            else {
                throw SourceParseDiagnostic(message: "Name a member marked @Owned or @Linked with a key path to it: "
                    + "@Outputs(of: \\Self.bell) for an owned member, @Outputs(of: \\Self.$chime) for a linked one.",
                    source: argument)
            }
            guard member.isLinked == path.hasPrefix("$") else {
                throw SourceParseDiagnostic(message: member.isLinked
                    ? "'\(member.handle)' is @Linked: name it by its door, @Outputs(of: \\Self.$\(member.handle))."
                    : "'\(member.handle)' is @Owned: name it by its property, @Outputs(of: \\Self.\(member.handle)).",
                    source: argument)
            }
            let handle = member.handle
            guard handled.insert(handle).inserted else {
                throw SourceParseDiagnostic(message: "'\(handle)' already has an @Outputs method. One method takes every "
                    + "output of a member: switch over it.", source: function.name)
            }
            // A dictionary of copies says which copy spoke: `(_ output: Member.Output, from id: MemberID<Member>)`.
            let parameters = function.signature.parameterClause.parameters
            let copyForm = "@Outputs(of: \\Self.\(handle)) mutating func name(_ output: Output, "
                + "from id: MemberID<\(member.typeName)>)"
            guard parameters.count == (member.isCopies ? 2 : 1),
                  !member.isCopies || parameters.last.map({ $0.firstName.text == "from" && StructModelSyntax.isMemberID($0.type) }) == true,
                  function.signature.effectSpecifiers?.asyncSpecifier == nil,
                  function.signature.returnClause == nil,
                  function.modifiers.contains(where: { $0.name.text == "mutating" }) else {
                throw SourceParseDiagnostic(message: member.isCopies
                    ? "Write the handler of the copies in '\(handle)' as \(copyForm): the output, the copy's id, no "
                        + "result, not async."
                    : "Write a handler as \(form): one parameter, the member's output, no result, not async.",
                    source: function.signature)
            }
            if let marked = ["Action", "Process", "Step"].first(where: {
                StructModelSyntax.attribute(named: $0, in: function.attributes) != nil
            }) {
                throw SourceParseDiagnostic(message: "A handler is not also @\(marked): it runs when its member's output "
                    + "arrives.", source: function.attributes)
            }
            return Handler(memberHandle: handle, method: function.name.sourceIdentifierName, declaration: function)
        }
    }

    /// The outputs that `handler` drops: each `.name` or `.name(_)` pattern of a case of its body's one `switch` over
    /// its parameter whose only statement is `break`. A `default:` case drops nothing: only a named output is dropped.
    static func droppedOutputs(of handler: FunctionDeclSyntax) -> [String] {
        guard let parameter = handler.signature.parameterClause.parameters.first,
              let statements = handler.body?.statements, statements.count == 1,
              let switched = statements.first?.item.as(ExpressionStmtSyntax.self)?.expression.as(SwitchExprSyntax.self)
                ?? statements.first?.item.as(SwitchExprSyntax.self),
              switched.subject.as(DeclReferenceExprSyntax.self)?.baseName.text
                == (parameter.secondName ?? parameter.firstName).text else { return [] }
        var dropped: [String] = []
        for element in switched.cases {
            guard let switchCase = element.as(SwitchCaseSyntax.self),
                  case .case(let label) = switchCase.label,
                  switchCase.statements.count == 1,
                  switchCase.statements.first?.item.as(BreakStmtSyntax.self) != nil else { continue }
            for item in label.caseItems where item.whereClause == nil {
                guard let pattern = item.pattern.as(ExpressionPatternSyntax.self) else { continue }
                var expression = pattern.expression
                if let call = expression.as(FunctionCallExprSyntax.self) {
                    guard call.arguments.allSatisfy({ $0.expression.is(DiscardAssignmentExprSyntax.self)
                        || $0.expression.as(PatternExprSyntax.self)?.pattern.is(WildcardPatternSyntax.self) == true })
                    else { continue }
                    expression = call.calledExpression
                }
                if let member = expression.as(MemberAccessExprSyntax.self), member.base == nil {
                    dropped.append(member.declName.baseName.text)
                }
            }
        }
        return dropped
    }

    private static func claimKind(_ variable: VariableDeclSyntax) throws -> System.ClaimKind? {
        if let attribute = StructModelSyntax.attribute(named: "Refinement", in: variable.attributes) {
            guard !variable.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
                  let binding = variable.bindings.first, let result = binding.typeAnnotation?.type,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                  let body = singleExpression(binding), let call = Gate.refinementInitializer(result: result, expression: body) else {
                throw SourceParseDiagnostic(message: "Construct the declared refinement type with every setting and state property.",
                    source: variable)
            }
            if let (node, message) = Gate.systemProjection(in: call) {
                throw SourceParseDiagnostic(message: message, source: node)
            }
            var roles: [String: String] = [:]
            for argument in call.arguments {
                guard let label = argument.label?.sourceIdentifierName else { continue }
                if let source = Gate.refinementMember(argument.expression) {
                    roles[label] = String(source.drop(while: { $0 == "$" }))
                }
            }
            return try .refinement(target: result.trimmedDescription, behavior: StructModelSyntax.refinementBehavior(attribute),
                roles: roles, formalName: StructModelSyntax.formalName(in: variable.attributes, swiftName: name))
        }
        if StructModelSyntax.attribute(named: "Invariant", in: variable.attributes) != nil { return .invariant }
        if StructModelSyntax.attribute(named: "Reachable", in: variable.attributes) != nil { return .reachable }
        if StructModelSyntax.attribute(named: "Temporal", in: variable.attributes) != nil { return .temporal }
        return nil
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

    /// The model with members written in `declaration`, or nil when it has none.
    package static func read(_ declaration: some DeclGroupSyntax, checked: Gate.DeclarationResult? = nil) throws -> System? {
        guard recognizes(declaration) else { return nil }
        guard let system = declaration.as(StructDeclSyntax.self) else {
            throw SourceParseDiagnostic(message: "Declare a system as a struct holding its models.", source: declaration)
        }
        // The stored properties and the claims. Everything else is the own part's.
        var stored: [(variable: VariableDeclSyntax, binding: PatternBindingSyntax, name: String)] = []
        var claims: [System.Claim] = []
        for item in system.memberBlock.members {
            guard let variable = item.decl.as(VariableDeclSyntax.self) else { continue }
            if let kind = try claimKind(variable) {
                guard variable.bindings.count == 1, let binding = variable.bindings.first,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                      let body = singleExpression(binding) else {
                    throw SourceParseDiagnostic(message: "Write the claim as one expression over the model's state.",
                        source: variable)
                }
                let formal = try StructModelSyntax.formalName(in: variable.attributes, swiftName: name)
                claims.append(.init(kind: kind, name: name, formalName: formal, body: body, declaration: variable))
                continue
            }
            guard !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
                  variable.bindings.count == 1, let binding = variable.bindings.first, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName else { continue }
            stored.append((variable, binding, name))
        }
        guard recognizes(system) else { return nil }
        // The system's own claims and its built-in checks share one property type. Swift keeps a claim's name apart
        // from the roles: both are properties of the system.
        for claim in claims where builtInCheckNames.contains(claim.name) {
            throw SourceParseDiagnostic(message: "Give the claim '\(claim.name)' a name that is not a built-in check "
                + "(\(builtInCheckNames.sorted().joined(separator: ", "))).", source: claim.declaration)
        }
        let qualifiers: Set<String> = ["Self", system.name.sourceIdentifierName]
        // A member is a stored property marked `@Owned` or `@Linked`. Any other stored property is own state.
        let marked = try stored.filter { try memberMark($0.variable) }
        let markedNames = Set(marked.map(\.name))
        // The system's own configuration: each stored `let` without a value that is no member. Its init sets them and
        // builds the members that have no value of their own.
        let configuration = try stored.filter { field in
            field.variable.bindingSpecifier.tokenKind == .keyword(.let) && field.binding.initializer == nil
                && !markedNames.contains(field.name)
        }.map { field -> (field: System.ConfigurationField, site: SyntaxIdentifier) in
            guard let type = field.binding.typeAnnotation?.type else {
                throw SourceParseDiagnostic(message: "Give the configuration field '\(field.name)' a type.", source: field.variable)
            }
            return (.init(name: field.name, type: type.trimmedDescription), field.variable.id)
        }
        let built = try initializedMembers(of: system, members: marked.map(\.name),
            configuration: Set(configuration.map(\.field.name)))
        let members = try marked.map {
            try member($0.variable, binding: $0.binding, name: $0.name, in: system, built: built.members[$0.name])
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
        let handlers = try handlers(of: system, members: instances, qualifiers: qualifiers)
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
        let removed = Set(members.map(\.site.id) + claims.map { Syntax($0.declaration).id }
            + models + configuration.map(\.site) + (built.initializer.map { [$0] } ?? [])
            + handlers.map { Syntax($0.declaration).id })
        // A handler is own code: it may not call or read a linked member either.
        let receivers = checked.map { Set($0.receivers.keys) } ?? Gate.processReceivers(in: system)
        let sendSites = try checkLinkedReachedByFrontDoor(system, peers: Set(members.filter(\.isLinked).map(\.handle)), handlers: handlers,
            removed: removed.subtracting(handlers.map { Syntax($0.declaration).id } + claims.map { Syntax($0.declaration).id }), receivers: receivers)
        let own = try ownPart(of: system, members: members, removed: removed, handlers: handlers,
                              receivers: receivers, settings: Set(configuration.map(\.site)))
        guard !members.isEmpty else {
            throw SourceParseDiagnostic(message: shapeMessage, source: system.name)
        }
        // The own actions and outputs are the model's inputs and outputs, under their own names.
        let ownLines = ownPassthroughs(own, in: system)
        return System(members: instances, requirements: requirements, handlers: handlers, sendSites: sendSites.sites,
            sentOperations: sendSites.operations,
            passthroughs: ownLines, claims: claims, own: own,
            configuration: configuration.map(\.field))
    }

    /// The case of a system's `Action` that holds the member's action that the passthrough `publicName` passes through.
    package static func inputCaseName(_ publicName: String) -> String { "_input_" + publicName }

    /// The case of a system's `Action` that holds an inside step of the member `handle`, as the member's own action.
    package static func insideCaseName(_ handle: String) -> String { "_inside_" + handle }

    /// The expression of a getter that is one expression, with or without `return`.
    private static func singleExpression(_ binding: PatternBindingSyntax) -> ExprSyntax? {
        let statements: CodeBlockItemListSyntax
        switch binding.accessorBlock?.accessors {
        case .getter(let body)?:
            statements = body
        case .accessors(let accessors)?:
            guard accessors.count == 1, let getter = accessors.first, getter.accessorSpecifier.tokenKind == .keyword(.get),
                  let body = getter.body else { return nil }
            statements = body.statements
        case nil:
            return nil
        }
        guard statements.count == 1, let item = statements.first?.item else { return nil }
        if case .expr(let expression) = item { return expression }
        if case .stmt(let statement) = item { return statement.as(ReturnStmtSyntax.self)?.expression }
        return nil
    }

    /// A stored property that holds one member model: `private(set) var phone = Phone()`.
    private static func member(_ variable: VariableDeclSyntax, binding: PatternBindingSyntax, name: String,
                               in system: StructDeclSyntax, built: FunctionCallExprSyntax?) throws -> System.Member {
        let notState = "'\(name)' is marked as a member, but it does not hold a model."
        guard !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
              binding.accessorBlock == nil else {
            throw SourceParseDiagnostic(message: notState + " " + shapeMessage, source: variable)
        }
        let many = "Hold many copies of one model in a dictionary keyed by the ids the app makes, starting empty: "
            + "`@Owned private(set) var \(name): [MemberID<Device>: Device] = [:]`."
        if let dictionary = binding.typeAnnotation?.type.as(DictionaryTypeSyntax.self) {
            var result = try copies(variable, binding: binding, dictionary: dictionary, name: name, many: many)
            var previous: [String: String]?
            for construction in Gate.linkedConstructors(in: system, copies: name) {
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
            return result
        }
        if binding.typeAnnotation?.type.is(ArrayTypeSyntax.self) == true || binding.initializer.map({
            $0.value.is(DictionaryExprSyntax.self) || $0.value.is(ArrayExprSyntax.self)
        }) == true {
            throw SourceParseDiagnostic(message: many, source: variable)
        }
        // The member's type is the type its initial value is built with. Swift checks that the type is a model.
        if built != nil, binding.initializer != nil {
            throw SourceParseDiagnostic(message: "The member '\(name)' has a value and the init builds it again. "
                + "Build it in one place.", source: variable)
        }
        if built == nil, binding.initializer == nil, isLinked(variable), let type = binding.typeAnnotation?.type {
            if let attribute = StructModelSyntax.attribute(named: "Linked", in: variable.attributes), attribute.arguments != nil {
                throw SourceParseDiagnostic(message: "Set capacity at the @Linked constructor, not on a required link.", source: attribute)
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
            return .init(label: label, value: try configurationValue(argument.expression, member: name))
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
        guard variable.bindingSpecifier.tokenKind == .keyword(.var), isLinked(variable) || variable.modifiers.contains(where: {
            ["private", "fileprivate"].contains($0.name.text) && $0.detail?.detail.text == "set"
        }) else {
            throw SourceParseDiagnostic(message: "Declare the member as `private(set) var \(name) = \(typeName)()`: "
                + "only the system's checked steps change a member.", source: variable)
        }
        // A model declared inside the system is visible here. Swift rejects the same members declared elsewhere,
        // because they are not `SystemMemberModel`s. A wired model is a member like any other, and so is a model with a
        // @Process: its turns are inside steps of the system.
        if let model = system.memberBlock.members.lazy.compactMap({ $0.decl.as(StructDeclSyntax.self) })
            .first(where: { $0.name.sourceIdentifierName == typeName }), !recognizes(model) {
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
            isLinked: isLinked(variable), capacity: try linkedCapacity(variable),
            initializedInInit: built != nil, bindings: links)
    }

    /// A stored dictionary of copies of one model: `@Owned private(set) var devices: [MemberID<Device>: Device] = [:]`.
    private static func copies(_ variable: VariableDeclSyntax, binding: PatternBindingSyntax, dictionary: DictionaryTypeSyntax,
                               name: String, many: String) throws -> System.Member {
        let model = dictionary.value.trimmedDescription
        guard StructModelSyntax.isMemberID(dictionary.key),
              let argument = dictionary.key.as(IdentifierTypeSyntax.self)?.genericArgumentClause?.arguments.first
                ?? dictionary.key.as(MemberTypeSyntax.self)?.genericArgumentClause?.arguments.first,
              argument.argument.as(TypeSyntax.self)?.trimmedDescription == model,
              let value = binding.initializer?.value.as(DictionaryExprSyntax.self),
              value.content.is(TokenSyntax.self) else {
            throw SourceParseDiagnostic(message: many, source: variable)
        }
        guard isLinked(variable) || variable.modifiers.contains(where: {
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
            isLinked: isLinked(variable), capacity: try linkedCapacity(variable))
        member.isCopies = true
        return member
    }

    /// The value of one argument a member is built with: a configuration field of the system (`count`, `self.count`,
    /// or the init's parameter of that name), or a literal.
    private static func configurationValue(_ expression: ExprSyntax, member: String) throws -> System.ConfigurationValue {
        if let name = expression.as(DeclReferenceExprSyntax.self), name.argumentNames == nil {
            return .field(name.baseName.sourceIdentifierName)
        }
        if let access = expression.as(MemberAccessExprSyntax.self), access.base?.as(DeclReferenceExprSyntax.self)?
            .baseName.tokenKind == .keyword(.self) {
            return .field(access.declName.baseName.sourceIdentifierName)
        }
        if isLiteral(expression) { return .literal(expression.trimmedDescription) }
        throw SourceParseDiagnostic(message: "Build the member '\(member)' from the model's configuration fields and "
            + "literals: this argument is neither.", source: expression)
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

    /// The members the system's init builds (`scc = SCC(count: count)`), and the init. Its other statements set the
    /// system's configuration fields from parameters of the same name (`self.count = count`); nothing else. A system
    /// without an init has none.
    private static func initializedMembers(of system: StructDeclSyntax, members: [String], configuration: Set<String>)
        throws -> (members: [String: FunctionCallExprSyntax], initializer: SyntaxIdentifier?) {
        let initializers = system.memberBlock.members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        guard let initializer = initializers.first else {
            if let field = configuration.sorted().first {
                throw SourceParseDiagnostic(message: "Set the configuration field '\(field)' in an init of "
                    + "'\(system.name.text)'.", source: system.name)
            }
            return ([:], nil)
        }
        guard initializers.count == 1 else {
            throw SourceParseDiagnostic(message: "A model with members has one init.", source: initializers[1])
        }
        let parameters = Set(initializer.signature.parameterClause.parameters.map {
            ($0.secondName ?? $0.firstName).sourceIdentifierName
        })
        let message = "The init of a model with members sets each configuration field from the parameter of its name "
            + "(`self.count = count`) and builds members (`scc = SCC(count: count)`), and does nothing else."
        var built: [String: FunctionCallExprSyntax] = [:], set: Set<String> = []
        for statement in initializer.body?.statements ?? [] {
            guard case .expr(let expression) = statement.item, let (left, value) = assignment(expression),
                  let target = assignedName(left) else {
                throw SourceParseDiagnostic(message: message, source: statement)
            }
            if members.contains(target), let call = value.as(FunctionCallExprSyntax.self), built[target] == nil {
                built[target] = call
                continue
            }
            if configuration.contains(target), parameters.contains(target),
               value.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == target,
               set.insert(target).inserted {
                continue
            }
            throw SourceParseDiagnostic(message: message, source: statement)
        }
        if let field = configuration.subtracting(set).sorted().first {
            throw SourceParseDiagnostic(message: "Set the configuration field '\(field)' in the init: "
                + "`self.\(field) = \(field)`.", source: initializer)
        }
        return (built, initializer.id)
    }

    /// The two sides of `a = b`, folded or not: the parser leaves it a sequence of three elements.
    private static func assignment(_ expression: ExprSyntax) -> (ExprSyntax, ExprSyntax)? {
        if let infix = expression.as(InfixOperatorExprSyntax.self), infix.operator.is(AssignmentExprSyntax.self) {
            return (infix.leftOperand, infix.rightOperand)
        }
        guard let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3 else { return nil }
        let elements = Array(sequence.elements)
        return elements[1].is(AssignmentExprSyntax.self) ? (elements[0], elements[2]) : nil
    }

    /// `name` or `self.name`.
    private static func assignedName(_ expression: ExprSyntax) -> String? {
        if let name = expression.as(DeclReferenceExprSyntax.self) { return name.baseName.sourceIdentifierName }
        if let access = expression.as(MemberAccessExprSyntax.self),
           access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
            return access.declName.baseName.sourceIdentifierName
        }
        return nil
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

    private static func keyPathMember(_ expression: ExprSyntax, qualifiers: Set<String>) -> String? {
        guard let path = expression.as(KeyPathExprSyntax.self), path.components.count == 1,
              case .property(let property)? = path.components.first?.component,
              property.declName.argumentNames == nil else { return nil }
        if let root = path.root {
            guard let name = root.as(IdentifierTypeSyntax.self)?.name.sourceIdentifierName, qualifiers.contains(name) else {
                return nil
            }
        }
        return property.declName.baseName.sourceIdentifierName
    }

    /// The capacity of a linked member's queues, `@Linked(capacity: 2)`: a whole-number literal of 1 or more. 1 when the
    /// mark says none.
    private static func linkedCapacity(_ variable: VariableDeclSyntax) throws -> Int {
        guard let attribute = StructModelSyntax.attribute(named: "Linked", in: variable.attributes),
              case .argumentList(let arguments)? = attribute.arguments, !arguments.isEmpty else { return 1 }
        guard arguments.count == 1, let argument = arguments.first, argument.label?.text == "capacity" else {
            throw SourceParseDiagnostic(message: "Write a linked member as @Linked or @Linked(capacity: 2).",
                source: attribute)
        }
        return try capacity(argument)
    }

    /// The capacity of a linked member's queues: a whole-number literal of 1 or more.
    private static func capacity(_ argument: LabeledExprSyntax) throws -> Int {
        if argument.expression.is(KeyPathExprSyntax.self) {
            throw SourceParseDiagnostic(message: "A capacity read from the model's Configuration is not supported yet. "
                + "Write the capacity as a number: capacity: 2.", source: argument)
        }
        guard let literal = argument.expression.as(IntegerLiteralExprSyntax.self),
              let value = Int(literal.literal.text.replacingOccurrences(of: "_", with: "")), value >= 1 else {
            throw SourceParseDiagnostic(message: "Write the capacity as a whole number of 1 or more: capacity: 2. "
                + "A message to or from a linked member waits for at least one place.", source: argument)
        }
        return value
    }

    /// The own part of `system`: the struct with `removed` (its members, its @Outputs methods and its claims) blanked
    /// out, its actions and the effects it requests. Nil when nothing is left but helpers and types.
    private static func ownPart(of system: StructDeclSyntax, members: [System.Member], removed: Set<SyntaxIdentifier>,
                                handlers: [Handler], receivers: Set<SyntaxIdentifier>, settings: Set<SyntaxIdentifier>) throws -> System.Own? {
        let kept = Array(system.memberBlock.members).filter { !removed.contains($0.decl.id) }
        let functions = kept.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let actions = functions.filter { StructModelSyntax.attribute(named: "Action", in: $0.attributes) != nil }
        let hasProcess = functions.contains { StructModelSyntax.attribute(named: "Process", in: $0.attributes) != nil }
        guard !actions.isEmpty || !handlers.isEmpty || hasProcess else {
            if let field = kept.compactMap({ $0.decl.as(VariableDeclSyntax.self) }).first(where: isStoredInstance) {
                throw SourceParseDiagnostic(message: "'\(field.bindings.first?.pattern.trimmedDescription ?? "")' is state of "
                    + "the model's own, which changes only through @Action methods of its own. If it holds a model, mark "
                    + "it @Owned or @Linked.", source: field)
            }
            return nil
        }
        // `pendingDeliveries` and `isIdle` are for the claims. Own code that reads them is checked by Swift, like code
        // that reads a member, and an action reads neither: a step does not depend on what waits or on what can run.
        let observing = try memberUsers(in: kept, handles: observedNames, receivers: receivers).actions
        if let function = kept.first(where: { observing.contains($0.decl.id) })?.decl.as(FunctionDeclSyntax.self) {
            throw SourceParseDiagnostic(message: "The action '\(function.name.text)' reads pendingDeliveries or isIdle. "
                + "They are for the model's claims: an action does not read them.", source: function.name)
        }
        // A linked member's door, `$chime`, is a use of the member too: an action that sends through it runs on the
        // whole model.
        let doors = Set(members.filter(\.isLinked).map { "$" + $0.handle })
        let handles = Set(members.map(\.handle)).union(observedNames).union(doors)
        let users = try memberUsers(in: kept, handles: handles, receivers: receivers)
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
        let omitted = hasProcess ? removed.subtracting(settings) : removed
        let view = try blanked(system, removing: omitted.union(users.helpers), emptying: users.actions)
        // A handler can work entirely on the members. It runs on the whole struct and needs no empty machine.
        if !handlers.isEmpty, requests.found.isEmpty, !StructModelSyntax.recognizes(view) { return nil }
        return System.Own(view: view, carriesConfiguration: hasProcess && !settings.isEmpty,
                          actions: names, actionLabels: labels, outputs: requests.found)
    }

    /// The own code that reads or calls a member, `phone`, `self.phone` or `\.phone`, itself or through another such
    /// helper: the helpers and computed properties, which the own part's model leaves out, and the actions, whose
    /// bodies it leaves empty. Swift checks that code; the model's step of an own action runs it on the whole struct.
    /// Stored state and initializers start without the members.
    private static func memberUsers(in kept: [MemberBlockItemSyntax], handles: Set<String>, receivers: Set<SyntaxIdentifier>) throws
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
                    body.statements = []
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
            if let access = node.parent?.as(MemberAccessExprSyntax.self), access.declName.id == node.id,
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

        init() {
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "outputs" {
                let name = member.declName.baseName.sourceIdentifierName
                if !found.contains(name) { found.append(name) }
            }
            return .visitChildren
        }
    }
}
