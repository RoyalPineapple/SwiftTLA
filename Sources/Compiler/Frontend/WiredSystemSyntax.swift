import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLA

/// Reads the members, the wiring, the claims and the own part of a model with a `@Wiring` property.
///
/// Its members are the stored properties that the wiring names by key path: models declared anywhere, named by their
/// types. Everything else the struct declares (stored state, `@Action` methods, helpers, the effects in
/// `@TLAModel(effects:)`) is its own part, one more box of the model, with the role `self`. The own part is compiled
/// as a model of its own, from the struct with the members, the wiring and the claims blanked out (`Own.view`). Own
/// code that reads or calls a member is left out of that model too; Swift checks it, and the model's step of an own
/// action runs the author's method on the whole struct.
///
/// The wiring has three words: `Wire`, `Passthrough` and `Ignored`. A `Wire` may start at an effect of the model's
/// own (`Wire(.alarm, to: \.phone, .ring)`) or end at an action of its own (`Wire(\.device, .low, to: .warn)`). The
/// reader reads only the model's own syntax. What a member declares reaches the model through the member's generated
/// types, and Swift checks each line against them. The claims read the whole struct: the own state and the members.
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
        }

        package struct Claim {
            package let kind: ClaimKind
            package let name: String
            package let body: ExprSyntax
            package let declaration: VariableDeclSyntax
        }

        /// The model's own state, actions and effects: the box `self`.
        package struct Own {
            /// The struct with its members, its wiring and its claims blanked out. Every source offset is the
            /// author's, so a diagnostic of the own part points at the authored code.
            package let view: StructDeclSyntax
            /// The `@Action` methods, by Swift name, in the order written. Each is an input of the model.
            package let actions: [String]
            /// The argument label of each parameter of each action in `actions`, `nil` for `_`.
            package let actionLabels: [[String?]]
            /// The effects the own part requests (`effects.name(...)`) that no `Wire` carries, in the order first
            /// written. Each leaves the model under its own name.
            package let outputs: [String]
        }

        package let members: [Member]
        package let wires: [Wire]
        /// The `@Outputs(of: \.member)` methods: each takes every output of its member, in a step of the model's own.
        package let handlers: [Handler]
        /// The `Passthrough` lines, after one implicit passthrough of the box `self` for each own action and output.
        package let passthroughs: [Passthrough]
        package let ignored: [Ignored]
        package let claims: [Claim]
        package let own: Own?
        /// The system's own configuration fields, in the order written. Its members' Configurations are built from them.
        package let configuration: [ConfigurationField]
        /// The `@Wiring` property.
        package let source: Syntax
    }

    /// The role of the model's own part, as a box of its system: `self`.
    package static let ownRole = "self"

    /// One `Wire(\.sender, .effect, to: \.receiver, .action, capacity: 2, as: "name")`
    /// statement. An end without a key path is the model's own: its `handle` is `ownRole`.
    package struct Wire {
        /// The explicit `Model.Action.Delivery` qualifier of an action that takes the effect's values.
        package struct ActionOwner {
            package let model: String
            package let actionType: String
        }

        package let senderHandle: String
        package let effect: String
        /// The case of the model's `Delivery` for a message waiting on the wire: the effect, or the `as:` name.
        package let deliveryName: String
        package let receiverHandle: String
        /// The Swift name of the receiver's action case.
        package let action: String
        /// The explicit `Model.Action.Delivery` qualifier of a payload reference.
        package let actionOwner: ActionOwner?
        package let actionExpression: MemberAccessExprSyntax
        /// The number of messages the wire's queue holds: the `capacity:` literal, or 1.
        package let capacity: Int
        package let call: FunctionCallExprSyntax
    }

    /// One `@Outputs(of: \.member) mutating func name(_ output: Member.Output)` method: it takes every output of the
    /// member, as the member's typed `Output`, on the whole model. For an `@Owned` member it runs inside the step that
    /// makes the output; for a `@Linked` member the output is in flight, and the method is a later step of its own.
    package struct Handler {
        package let memberHandle: String
        /// The method's Swift name.
        package let method: String
        package let declaration: FunctionDeclSyntax
        /// The number of outputs that wait for the method: the `capacity:` literal, or 1.
        package let capacity: Int
        /// The outputs whose case of the method's `switch` only breaks: they wait in no queue and make no step, as
        /// the member had not made them.
        package var dropped: [String] { WiredSystemSyntax.droppedOutputs(of: declaration) }
    }

    /// One `Passthrough(\.member, .name)` or `Passthrough(\.member, .name, as: "publicName")` statement, or the
    /// implicit passthrough of an own action or output of the model, whose `memberHandle` is `ownRole`. Only Swift
    /// knows whether a written line's `name` is an action or an effect of the member.
    package struct Passthrough {
        package let memberHandle: String
        /// The member's action or effect.
        package let name: String
        /// The name of the system's action or effect: `name`, or the `as:` string.
        package let publicName: String
        /// The line, or the own action or effect it stands for.
        package let source: Syntax
    }

    /// One `Ignored(\.member, .a, .b)` statement: effects of the member that the system drops.
    package struct Ignored {
        package let memberHandle: String
        package let effects: [String]
        package let call: FunctionCallExprSyntax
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

    private static func isLinked(_ variable: VariableDeclSyntax) -> Bool {
        StructModelSyntax.attribute(named: "Linked", in: variable.attributes) != nil
    }

    /// A peer goes through the front door: the model does not own it, so its own actions, steps and helpers reach it
    /// only through the wiring, never by calling it or reading it. Its claims may read it: the check sees everything.
    /// `removed` holds the parts that are no own code (members, wiring, claims, the init that builds the members).
    private static func checkLinkedReachedByFrontDoor(_ system: StructDeclSyntax, peers: Set<String>,
                                                 removed: Set<SyntaxIdentifier>) throws {
        guard !peers.isEmpty else { return }
        for item in system.memberBlock.members where !removed.contains(Syntax(item.decl).id) {
            let finder = LinkedReferenceFinder(peers: peers)
            // An `@Outputs(of: \Self.chime)` names its member in the attribute: only the method's body is own code.
            if let function = item.decl.as(FunctionDeclSyntax.self), isHandler(function) {
                function.body.map { finder.walk($0) }
            } else {
                finder.walk(item.decl)
            }
            if let found = finder.found {
                let name = found.baseName.text
                if name == "look" {
                    throw SourceParseDiagnostic(message: "Only a claim reads a @Linked member with look: the model's own "
                        + "code learns about it from its outputs, in an @Outputs method.", source: found)
                }
                throw SourceParseDiagnostic(message: "'\(name)' is @Linked: the model does not own it, so its own code "
                    + "cannot call it or read it. Send it an action with $\(name).send(_:), and take its outputs in an "
                    + "@Outputs method; a claim reads it with look($\(name).field). Mark it @Owned to own it.", source: found)
            }
        }
    }

    /// Finds the first use of a peer's name as a value: `chime`, `self.chime`, but not `other.chime`.
    private final class LinkedReferenceFinder: SyntaxVisitor {
        let peers: Set<String>
        var found: DeclReferenceExprSyntax?

        init(peers: Set<String>) {
            self.peers = peers
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            // `look` opens what a door shows: a claim's word.
            if found == nil, node.baseName.text == "look", node.parent?.is(FunctionCallExprSyntax.self) == true {
                found = node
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
    }

    package static func isWiring(_ variable: VariableDeclSyntax) -> Bool {
        StructModelSyntax.attribute(named: "Wiring", in: variable.attributes) != nil
    }

    /// Whether `declaration` is a system: it has a `@Wiring` property.
    package static func recognizes(_ declaration: some DeclGroupSyntax) -> Bool {
        declaration.memberBlock.members.contains {
            $0.decl.as(VariableDeclSyntax.self).map { isWiring($0) || isMarkedMember($0) } == true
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
                  case .argumentList(let arguments)? = attribute.arguments, (1...2).contains(arguments.count),
                  let argument = arguments.first, argument.label?.text == "of",
                  arguments.count == 1 || arguments.last?.label?.text == "capacity" else {
                throw SourceParseDiagnostic(message: "Write a handler as \(form).", source: function.attributes)
            }
            let capacity = try arguments.count == 2 ? Self.capacity(arguments.last!) : 1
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
            if arguments.count == 2, !member.isLinked {
                throw SourceParseDiagnostic(message: "'\(handle)' is @Owned: its outputs wait nowhere, since the method "
                    + "takes each inside the step that makes it. Remove 'capacity:'; it is for a @Linked member's outputs, "
                    + "which are in flight.", source: arguments.last!)
            }
            guard handled.insert(handle).inserted else {
                throw SourceParseDiagnostic(message: "'\(handle)' already has an @Outputs method. One method takes every "
                    + "output of a member: switch over it.", source: function.name)
            }
            guard function.signature.parameterClause.parameters.count == 1,
                  function.signature.effectSpecifiers?.asyncSpecifier == nil,
                  function.signature.returnClause == nil,
                  function.modifiers.contains(where: { $0.name.text == "mutating" }) else {
                throw SourceParseDiagnostic(message: "Write a handler as \(form): one parameter, the member's output, no "
                    + "result, not async.", source: function.signature)
            }
            if let marked = ["Action", "Process", "Step"].first(where: {
                StructModelSyntax.attribute(named: $0, in: function.attributes) != nil
            }) {
                throw SourceParseDiagnostic(message: "A handler is not also @\(marked): it runs when its member's output "
                    + "arrives.", source: function.attributes)
            }
            return Handler(memberHandle: handle, method: function.name.sourceIdentifierName, declaration: function,
                           capacity: capacity)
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

    private static func claimKind(_ variable: VariableDeclSyntax) -> System.ClaimKind? {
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
    package static let builtInCheckNames: Set<String> = [SystemFormalNames.overfillCheckName]

    private static let shapeMessage = "A model with members declares each member as `@Owned private(set) var name = Model()` "
        + "and names it in its one @Wiring property. Its other stored properties and its @Action methods are its own."

    /// The system written in `declaration`, or nil when it has no `@Wiring` property.
    package static func read(_ declaration: some DeclGroupSyntax) throws -> System? {
        guard recognizes(declaration) else { return nil }
        guard let system = declaration.as(StructDeclSyntax.self) else {
            throw SourceParseDiagnostic(message: "Declare a system as a struct holding its models.", source: declaration)
        }
        // The stored properties a wiring line may name, the claims and the wiring. Everything else is the own part's.
        var stored: [(variable: VariableDeclSyntax, binding: PatternBindingSyntax, name: String)] = []
        var claims: [System.Claim] = [], wirings: [VariableDeclSyntax] = []
        for item in system.memberBlock.members {
            guard let variable = item.decl.as(VariableDeclSyntax.self) else { continue }
            if isWiring(variable) {
                wirings.append(variable)
                continue
            }
            if let kind = claimKind(variable) {
                guard variable.bindings.count == 1, let binding = variable.bindings.first,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                      let body = singleExpression(binding) else {
                    throw SourceParseDiagnostic(message: "Write the claim as one expression over the model's state.",
                        source: variable)
                }
                claims.append(.init(kind: kind, name: name, body: body, declaration: variable))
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
        guard wirings.count <= 1 else {
            throw SourceParseDiagnostic(message: "Declare one @Wiring property in a system.", source: wirings[1])
        }
        var statements: [CodeBlockItemSyntax] = []
        if let wiring = wirings.first {
            guard let binding = wiring.bindings.first, case .getter(let body)? = binding.accessorBlock?.accessors else {
                throw SourceParseDiagnostic(message: "Write the wiring as the body of `@Wiring var wires: Wires<Self> { ... }`.",
                    source: wiring)
            }
            statements = Array(body)
        }
        let handles = Set(stored.map(\.name))
        let qualifiers: Set<String> = ["Self", system.name.sourceIdentifierName]
        var wires: [Wire] = [], lines: [Passthrough] = [], ignored: [Ignored] = []
        for statement in statements {
            guard case .expr(let expression) = statement.item, let call = expression.as(FunctionCallExprSyntax.self) else {
                throw SourceParseDiagnostic(message: lineMessage, source: statement)
            }
            switch call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text {
            case "Wire": wires.append(try wire(call, handles: handles, qualifiers: qualifiers))
            case "Passthrough": lines.append(try passthrough(call, handles: handles, qualifiers: qualifiers))
            case "Ignored": ignored.append(try ignoredEffects(call, handles: handles, qualifiers: qualifiers))
            default: throw SourceParseDiagnostic(message: lineMessage, source: statement)
            }
        }
        // A member is a stored property marked `@Owned` or `@Linked`. Any other stored property is own
        // state, and a wiring line cannot name it.
        let marked = try stored.filter { try memberMark($0.variable) }
        let markedNames = Set(marked.map(\.name))
        let wireEnds: [(handle: String, source: Syntax)] = wires.flatMap { wire in
            [(wire.senderHandle, Syntax(wire.call)), (wire.receiverHandle, Syntax(wire.call))]
        }
        let named: [(handle: String, source: Syntax)] = wireEnds + lines.map { ($0.memberHandle, $0.source) }
            + ignored.map { ($0.memberHandle, Syntax($0.call)) }
        if let unmarked = named.first(where: { !markedNames.contains($0.handle) && $0.handle != ownRole }),
           stored.contains(where: { $0.name == unmarked.handle }) {
            throw SourceParseDiagnostic(message: "Mark '\(unmarked.handle)' @Owned or @Linked: a stored property the wiring names is a "
                + "member, and every member says how it runs.", source: unmarked.source)
        }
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
        let handlers = try handlers(of: system, members: members, qualifiers: qualifiers)
        let handled = Set(handlers.map(\.memberHandle))
        // A member with an @Outputs method gives it every output: no wiring line also takes one.
        if let wire = wires.first(where: { handled.contains($0.senderHandle) }) {
            throw SourceParseDiagnostic(message: "'\(wire.senderHandle)' gives its outputs to its @Outputs method. Handle "
                + "'\(wire.effect)' there instead of in a Wire.", source: wire.call)
        }
        if let line = ignored.first(where: { handled.contains($0.memberHandle) }) {
            throw SourceParseDiagnostic(message: "'\(line.memberHandle)' gives its outputs to its @Outputs method. Drop "
                + "an output there with `break` instead of Ignored.", source: line.call)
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
        // The own part is the rest: not the members, the wiring, the claims, the models declared inside, or the
        // configuration and the init that builds the members.
        let models = system.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .filter { ModelSourceCompiler.modelAttribute(in: $0) != nil }.map { Syntax($0).id }
        let removed = Set(members.map(\.site.id) + wirings.map { Syntax($0).id } + claims.map { Syntax($0.declaration).id }
            + models + configuration.map(\.site) + (built.initializer.map { [$0] } ?? [])
            + handlers.map { Syntax($0.declaration).id })
        // A handler is own code: it may not call or read a linked member either.
        try checkLinkedReachedByFrontDoor(system, peers: Set(members.filter(\.isLinked).map(\.handle)),
            removed: removed.subtracting(handlers.map { Syntax($0.declaration).id }))
        let own = try ownPart(of: system, members: members, removed: removed, wires: wires, handlers: handlers)
        // A configured model builds its members in its init and is rebuilt from its Configuration for each step, so
        // its own actions and @Outputs methods may reach its members. State of its own would need the init to start it
        // too: not yet.
        if let own, let first = configuration.first,
           let field = own.view.memberBlock.members.compactMap({ $0.decl.as(VariableDeclSyntax.self) }).first(where: isStoredInstance) {
            throw SourceParseDiagnostic(message: "A model with members and a configuration ('\(first.field.name)') holds "
                + "no state of its own yet. Move '\(field.bindings.first?.pattern.trimmedDescription ?? "")' into a "
                + "member.", source: field)
        }
        try checkOwnEnds(of: wires, own: own, in: system)
        if let wire = wires.first(where: { $0.actionOwner.map { generatedNames.contains($0.model) } == true }),
           let owner = wire.actionOwner {
            throw SourceParseDiagnostic(message: "Rename the model '\(owner.model)': a system declares its own '\(owner.model)'.",
                source: wire.actionExpression)
        }
        guard !members.isEmpty else {
            throw SourceParseDiagnostic(message: shapeMessage, source: system.name)
        }
        var wired: Set<String> = []
        for wire in wires where !wired.insert(wire.senderHandle + "." + wire.effect).inserted {
            throw SourceParseDiagnostic(message: "An effect has at most one wire: '\(wire.senderHandle).\(wire.effect)' "
                + "is already wired.", source: wire.call)
        }
        // A message waiting on a wire is a case of the model's `Delivery`, named after the wire's effect.
        var deliveries: Set<String> = []
        for wire in wires where !deliveries.insert(wire.deliveryName).inserted {
            throw SourceParseDiagnostic(message: "Two wires of '\(system.name.text)' carry a message named "
                + "'\(wire.deliveryName)', so its pendingDeliveries cannot tell them apart. Name the messages of one "
                + "wire with as: \"name\".", source: wire.call)
        }
        // Every effect is named in exactly one line. A passthrough may name an action; naming it twice is an error too.
        var namedOnce = wired
        for line in lines where !namedOnce.insert(line.memberHandle + "." + line.name).inserted {
            throw SourceParseDiagnostic(message: "'\(line.memberHandle).\(line.name)' is already named in the wiring. "
                + "Name each effect in one Wire, Passthrough or Ignored line, and pass each action through once.",
                source: line.source)
        }
        for line in ignored {
            for effect in line.effects where !namedOnce.insert(line.memberHandle + "." + effect).inserted {
                throw SourceParseDiagnostic(message: "'\(line.memberHandle).\(effect)' is already named in the wiring. "
                    + "Name each effect in one Wire, Passthrough or Ignored line.", source: line.call)
            }
        }
        // The own actions and outputs are the model's under their own names, next to the passthroughs.
        let ownLines = ownPassthroughs(own, in: system)
        let ownNames = Set(ownLines.map(\.publicName))
        for line in lines where ownNames.contains(line.publicName) {
            throw SourceParseDiagnostic(message: "The name '\(line.publicName)' is an action or effect of "
                + "'\(system.name.text)' itself. Give the passthrough another name with as: \"name\".", source: line.source)
        }
        // The public names share the system's `Action` with the deliveries.
        var publicNames = Set(wires.map { wire in
            SystemFormalNames.deliveryStepName(from: wire.senderHandle, effect: wire.effect)
        })
        publicNames.formUnion(members.map { insideCaseName($0.handle) } + (own == nil ? [] : [insideCaseName(ownRole)]))
        for line in ownLines + lines where !publicNames.insert(line.publicName).inserted
            || !publicNames.insert(inputCaseName(line.publicName)).inserted {
            throw SourceParseDiagnostic(message: "The name '\(line.publicName)' is used twice in '\(system.name.text)'. "
                + "Give the passthrough another name with as: \"name\".", source: line.source)
        }
        return System(members: members, wires: wires, handlers: handlers, passthroughs: ownLines + lines, ignored: ignored,
            claims: claims, own: own, configuration: configuration.map(\.field),
            source: wirings.first.map { Syntax($0) } ?? Syntax(system.name))
    }

    /// The case of a system's `Action` that holds the member's action that the passthrough `publicName` passes through.
    package static func inputCaseName(_ publicName: String) -> String { "_input_" + publicName }

    /// The case of a system's `Action` that holds an inside step of the member `handle`, as the member's own action.
    package static func insideCaseName(_ handle: String) -> String { "_inside_" + handle }

    private static let lineMessage = "Write each line of a wiring as Wire(\\.sender, .effect, to: \\.receiver, .action), "
        + "Passthrough(\\.member, .name) or Ignored(\\.member, .effect, ...)."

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
        let notState = "'\(name)' is named in the wiring, so it is a member, but it does not hold a model."
        guard !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
              binding.accessorBlock == nil else {
            throw SourceParseDiagnostic(message: notState + " " + shapeMessage, source: variable)
        }
        let many = "Members stored in a collection (many copies of one model) are not supported in a system yet. "
            + "Declare each member as its own property."
        if let type = binding.typeAnnotation?.type, type.is(DictionaryTypeSyntax.self) || type.is(ArrayTypeSyntax.self) {
            throw SourceParseDiagnostic(message: many, source: variable)
        }
        if let value = binding.initializer?.value, value.is(DictionaryExprSyntax.self) || value.is(ArrayExprSyntax.self) {
            throw SourceParseDiagnostic(message: many, source: variable)
        }
        // The member's type is the type its initial value is built with. Swift checks that the type is a model.
        if built != nil, binding.initializer != nil {
            throw SourceParseDiagnostic(message: "The member '\(name)' has a value and the init builds it again. "
                + "Build it in one place.", source: variable)
        }
        guard let call = built ?? binding.initializer?.value.as(FunctionCallExprSyntax.self),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let typeName = typeSpelling(call.calledExpression) else {
            throw SourceParseDiagnostic(message: notState + " " + shapeMessage, source: variable)
        }
        // A member built with arguments has a Configuration: each argument is one of its configuration fields, and
        // its value is one of the system's own configuration fields (in the init) or a literal.
        let configuration = try call.arguments.isEmpty ? nil : call.arguments.map { argument -> System.ConfigurationArgument in
            guard let label = argument.label?.text else {
                throw SourceParseDiagnostic(message: "Build the member '\(name)' with labeled arguments, one for each "
                    + "of its configuration fields.", source: argument)
            }
            return .init(label: label, value: try configurationValue(argument.expression, member: name))
        }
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
            isLinked: isLinked(variable))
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

    /// `.name`: a member's action or effect, without arguments.
    private static func memberName(_ argument: LabeledExprSyntax) -> String? {
        guard argument.label == nil, let reference = argument.expression.as(MemberAccessExprSyntax.self),
              reference.base == nil, reference.declName.argumentNames == nil else { return nil }
        return reference.declName.baseName.sourceIdentifierName
    }

    /// Whether `name` is one plain Swift identifier: no keyword, no backticks, no `$`.
    private static func isIdentifier(_ name: String) -> Bool {
        let tokens = Parser.parse(source: name).tokens(viewMode: .sourceAccurate).filter { $0.tokenKind != .endOfFile }
        guard tokens.count == 1, let token = tokens.first, token.text == name, name != "_" else { return false }
        return token.tokenKind == .identifier(name)
    }

    private static func passthrough(_ call: FunctionCallExprSyntax, handles: Set<String>, qualifiers: Set<String>) throws
        -> Passthrough {
        let form = "Passthrough(\\.member, .name) or Passthrough(\\.member, .name, as: \"publicName\")"
        let arguments = Array(call.arguments)
        guard arguments.count == 2 || (arguments.count == 3 && arguments[2].label?.text == "as"),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, arguments[0].label == nil else {
            throw SourceParseDiagnostic(message: "Write a passthrough as \(form).", source: call)
        }
        guard let member = keyPathMember(arguments[0].expression, qualifiers: qualifiers), handles.contains(member) else {
            throw SourceParseDiagnostic(message: "Name the member with a key path to it: \\.member.", source: arguments[0])
        }
        guard let name = memberName(arguments[1]) else {
            throw SourceParseDiagnostic(message: "Name the action or effect of '\(member)' as .name.", source: arguments[1])
        }
        var publicName = name
        if arguments.count == 3 {
            publicName = try givenName(arguments[2], naming: "the passthrough", as: "an action or effect name")
        }
        return Passthrough(memberHandle: member, name: name, publicName: publicName, source: Syntax(call))
    }

    /// The name an `as: "name"` argument gives: a string literal that is a Swift identifier. `naming` and `role` say
    /// what is named, and what Swift accepts the name as.
    private static func givenName(_ argument: LabeledExprSyntax, naming: String, as role: String) throws -> String {
        guard let literal = argument.expression.as(StringLiteralExprSyntax.self), let value = literal.representedLiteralValue else {
            throw SourceParseDiagnostic(message: "Give the new name as a string literal: as: \"name\".", source: argument)
        }
        guard isIdentifier(value) else {
            throw SourceParseDiagnostic(message: "'\(value)' is not a valid Swift identifier. "
                + "Give \(naming) a name that Swift accepts as \(role).", source: argument)
        }
        return value
    }

    /// The number a `capacity:` argument gives: a whole-number literal of 1 or more.
    private static func capacity(_ argument: LabeledExprSyntax) throws -> Int {
        if argument.expression.is(KeyPathExprSyntax.self) {
            throw SourceParseDiagnostic(message: "A capacity read from the model's Configuration is not supported yet: "
                + "a model with members has no Configuration. Write the capacity as a number: capacity: 2.",
                source: argument)
        }
        guard let literal = argument.expression.as(IntegerLiteralExprSyntax.self),
              let value = Int(literal.literal.text.replacingOccurrences(of: "_", with: "")), value >= 1 else {
            throw SourceParseDiagnostic(message: "Write the capacity as a whole number of 1 or more: capacity: 2. "
                + "A wire's queue holds at least one message.", source: argument)
        }
        return value
    }

    private static func ignoredEffects(_ call: FunctionCallExprSyntax, handles: Set<String>, qualifiers: Set<String>) throws
        -> Ignored {
        let arguments = Array(call.arguments)
        guard arguments.count >= 2, arguments[0].label == nil, call.trailingClosure == nil,
              call.additionalTrailingClosures.isEmpty else {
            throw SourceParseDiagnostic(message: "Write the dropped effects as Ignored(\\.member, .effect, ...).", source: call)
        }
        guard let member = keyPathMember(arguments[0].expression, qualifiers: qualifiers), handles.contains(member) else {
            throw SourceParseDiagnostic(message: "Name the member with a key path to it: \\.member.", source: arguments[0])
        }
        let effects = try arguments.dropFirst().map { argument in
            guard let effect = memberName(argument) else {
                throw SourceParseDiagnostic(message: "Name each effect of '\(member)' as .name.", source: argument)
            }
            return effect
        }
        return Ignored(memberHandle: member, effects: effects, call: call)
    }

    /// A wire between two members, `Wire(\.sender, .effect, to: \.receiver, .action)`, from a member to an action of
    /// the model's own, `Wire(\.sender, .effect, to: .action)`, or from an effect of the model's own to a member,
    /// `Wire(.effect, to: \.receiver, .action)`. Each may end with `capacity:` and `as:`.
    private static func wire(_ call: FunctionCallExprSyntax, handles: Set<String>, qualifiers: Set<String>) throws -> Wire {
        let form = "Wire(\\.sender, .effect, to: \\.receiver, .action), Wire(\\.sender, .effect, to: .ownAction) or "
            + "Wire(.ownEffect, to: \\.receiver, .action)"
        var arguments = Array(call.arguments)
        if let lossy = arguments.first(where: { ["lossy", "unaccepted"].contains($0.label?.text) }) {
            throw SourceParseDiagnostic(message: "A wire delivers every message: a message its receiver refuses waits. "
                + "Remove '\(lossy.label?.text ?? "")'.", source: lossy)
        }
        var deliveryName: String?
        if let last = arguments.last, last.label?.text == "as" {
            deliveryName = try givenName(last, naming: "the wire's messages", as: "a case of the model's Delivery")
            arguments.removeLast()
        }
        var capacity = 1
        if let last = arguments.last, last.label?.text == "capacity" {
            capacity = try Self.capacity(last)
            arguments.removeLast()
        }
        guard let to = arguments.firstIndex(where: { $0.label?.text == "to" }), (1...2).contains(to),
              (1...2).contains(arguments.count - to), arguments.count <= 4,
              arguments.indices.allSatisfy({ $0 == to || arguments[$0].label == nil }),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw SourceParseDiagnostic(message: "Write a wire as \(form).", source: call)
        }
        var sender = ownRole
        if to == 2 {
            guard let member = keyPathMember(arguments[0].expression, qualifiers: qualifiers), handles.contains(member) else {
                throw SourceParseDiagnostic(message: "Name the sending member with a key path to it: \\.member.",
                    source: arguments[0])
            }
            sender = member
        }
        let effectArgument = arguments[to - 1]
        guard let effect = effectArgument.expression.as(MemberAccessExprSyntax.self), effect.base == nil,
              effect.declName.argumentNames == nil else {
            throw SourceParseDiagnostic(message: "Name the effect of '\(sender)' as .name.", source: effectArgument)
        }
        var receiver = ownRole
        if arguments.count - to == 2 {
            guard let member = keyPathMember(arguments[to].expression, qualifiers: qualifiers), handles.contains(member) else {
                throw SourceParseDiagnostic(message: "Name the receiving member with a key path to it: \\.member.",
                    source: arguments[to])
            }
            receiver = member
        }
        guard sender != ownRole || receiver != ownRole else {
            throw SourceParseDiagnostic(message: "A wire has a member at one end at least. Write it as \(form).", source: call)
        }
        let actionArgument = arguments[arguments.count - 1]
        guard let action = actionArgument.expression.as(MemberAccessExprSyntax.self), action.declName.argumentNames == nil else {
            throw SourceParseDiagnostic(message: "Name the receiver's action as .name, or as Model.Action.Delivery.name "
                + "when it takes the effect's values.", source: actionArgument)
        }
        var owner: Wire.ActionOwner?
        if let base = action.base {
            guard let delivery = base.as(MemberAccessExprSyntax.self), delivery.declName.baseName.sourceIdentifierName == "Delivery",
                  let actionType = delivery.base?.as(MemberAccessExprSyntax.self),
                  let model = actionType.base?.as(DeclReferenceExprSyntax.self) else {
                throw SourceParseDiagnostic(message: "Name the payload action as Receiver.Action.Delivery.name.",
                    source: actionArgument)
            }
            owner = .init(model: model.baseName.sourceIdentifierName,
                actionType: actionType.declName.baseName.sourceIdentifierName)
        }
        let effectName = effect.declName.baseName.sourceIdentifierName
        return Wire(senderHandle: sender, effect: effectName, deliveryName: deliveryName ?? effectName,
            receiverHandle: receiver, action: action.declName.baseName.sourceIdentifierName, actionOwner: owner,
            actionExpression: action, capacity: capacity, call: call)
    }

    /// The own part of `system`: the struct with `removed` (its members, its wiring and its claims) blanked out, its
    /// actions and the effects it requests that no wire carries. Nil when nothing is left but helpers and types.
    private static func ownPart(of system: StructDeclSyntax, members: [System.Member], removed: Set<SyntaxIdentifier>,
                                wires: [Wire], handlers: [Handler]) throws -> System.Own? {
        let kept = Array(system.memberBlock.members).filter { !removed.contains($0.decl.id) }
        let functions = kept.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let actions = functions.filter { StructModelSyntax.attribute(named: "Action", in: $0.attributes) != nil }
        let steps = actions.count + handlers.count
            + functions.filter { StructModelSyntax.attribute(named: "Process", in: $0.attributes) != nil }.count
        guard steps > 0 else {
            if let field = kept.compactMap({ $0.decl.as(VariableDeclSyntax.self) }).first(where: isStoredInstance) {
                throw SourceParseDiagnostic(message: "'\(field.bindings.first?.pattern.trimmedDescription ?? "")' is not named "
                    + "in the wiring. A model that holds another model names it in its @Wiring; state of the model's own "
                    + "changes only through @Action methods of its own.", source: field)
            }
            return nil
        }
        // `pendingDeliveries` and `isIdle` are for the claims. Own code that reads them is checked by Swift, like code
        // that reads a member, and an action reads neither: a step does not depend on what waits or on what can run.
        let observing = try memberUsers(in: kept, handles: observedNames).actions
        if let function = kept.first(where: { observing.contains($0.decl.id) })?.decl.as(FunctionDeclSyntax.self) {
            throw SourceParseDiagnostic(message: "The action '\(function.name.text)' reads pendingDeliveries or isIdle. "
                + "They are for the model's claims: an action does not read them.", source: function.name)
        }
        // A linked member's door, `$chime`, is a use of the member too: an action that sends through it runs on the
        // whole model.
        let doors = Set(members.filter(\.isLinked).map { "$" + $0.handle })
        let users = try memberUsers(in: kept, handles: Set(members.map(\.handle)).union(observedNames).union(doors))
        let requests = EffectRequests()
        for item in kept where item.decl.is(FunctionDeclSyntax.self) || item.decl.is(VariableDeclSyntax.self)
            || item.decl.is(InitializerDeclSyntax.self) {
            requests.walk(item)
        }
        // A handler runs as a step of the model's own: the effects it requests are the own part's too.
        handlers.forEach { requests.walk($0.declaration) }
        let names = actions.map(\.name.sourceIdentifierName)
        let wired = Set(wires.filter { $0.senderHandle == ownRole }.map(\.effect))
        if let both = names.first(where: { requests.found.contains($0) || wired.contains($0) }) {
            throw SourceParseDiagnostic(message: "'\(both)' names both an action and an effect of '\(system.name.text)'. "
                + "Rename one.", source: system.name)
        }
        let labels = actions.map { action in
            action.signature.parameterClause.parameters.map { $0.firstName.tokenKind == .wildcard ? nil : $0.firstName.text }
        }
        return System.Own(view: try blanked(system, removing: removed.union(users.helpers), emptying: users.actions),
            actions: names, actionLabels: labels, outputs: requests.found.filter { !wired.contains($0) })
    }

    /// The own code that reads or calls a member, `phone`, `self.phone` or `\.phone`, itself or through another such
    /// helper: the helpers and computed properties, which the own part's model leaves out, and the actions, whose
    /// bodies it leaves empty. Swift checks that code; the model's step of an own action runs it on the whole struct.
    /// Stored state and initializers start without the members.
    private static func memberUsers(in kept: [MemberBlockItemSyntax], handles: Set<String>) throws
        -> (helpers: Set<SyntaxIdentifier>, actions: Set<SyntaxIdentifier>) {
        let code = kept.filter {
            !($0.decl.is(StructDeclSyntax.self) || $0.decl.is(EnumDeclSyntax.self)
                || $0.decl.is(ClassDeclSyntax.self) || $0.decl.is(ActorDeclSyntax.self))
        }
        var names = handles, users: Set<SyntaxIdentifier> = [], growing = true
        while growing {
            growing = false
            for item in code where !users.contains(item.decl.id) {
                let use = MemberUse(handles: names)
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

    /// A wire's own end names the model's own part: an own action that exists, or an effect of a model with an own part.
    private static func checkOwnEnds(of wires: [Wire], own: System.Own?, in system: StructDeclSyntax) throws {
        for wire in wires where wire.senderHandle == ownRole || wire.receiverHandle == ownRole {
            guard let own else {
                throw SourceParseDiagnostic(message: "'\(system.name.text)' has no @Action methods of its own: "
                    + "a wire has a member at each end.", source: wire.call)
            }
            if wire.receiverHandle == ownRole, !own.actions.contains(wire.action) {
                throw SourceParseDiagnostic(message: "'\(wire.action)' is not an @Action method of '\(system.name.text)'.",
                    source: wire.actionExpression)
            }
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

        init(handles: Set<String>) {
            self.handles = handles
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            let name = node.baseName.sourceIdentifierName
            guard found == nil, handles.contains(name) else { return .visitChildren }
            if let access = node.parent?.as(MemberAccessExprSyntax.self), access.declName.id == node.id,
               access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind != .keyword(.self) {
                return .visitChildren
            }
            found = (name, Syntax(node))
            return .skipChildren
        }
    }

    /// The effects the code it walks requests, `effects.name(...)`, by base name in the order first written.
    private final class EffectRequests: SyntaxVisitor {
        private(set) var found: [String] = []

        init() {
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "effects" {
                let name = member.declName.baseName.sourceIdentifierName
                if !found.contains(name) { found.append(name) }
            }
            return .visitChildren
        }
    }
}
