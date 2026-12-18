import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLA

/// Reads the members, the wiring and the claims of a system: a `@TLAModel` struct with one `@Wiring` property.
///
/// A system has no state and no actions of its own. Its stored properties are its members: models declared anywhere,
/// named by their types. Its wiring has three words: `Wire`, `Passthrough` and `Ignored`. The reader reads only the
/// system's own syntax. What a member declares (its effects, its actions, their arguments) reaches the system through
/// the member's generated types, and Swift checks each line against them: whether a passthrough names an action or an
/// effect, and whether the wiring names every effect of every member. Its claims read the members' state.
package enum WiredSystemSyntax {
    package struct System {
        package struct Member {
            /// The stored property: the member's role.
            package let handle: String
            /// The member's model type, as the system spells it: `Phone` or `Devices.Phone`.
            package let typeName: String
            package let site: Syntax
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

        package let members: [Member]
        package let wires: [Wire]
        package let passthroughs: [Passthrough]
        package let ignored: [Ignored]
        package let claims: [Claim]
        /// The `@Wiring` property.
        package let source: Syntax
    }

    /// One `Wire(\.sender, .effect, to: \.receiver, .action, unaccepted: .discard)` statement.
    package struct Wire {
        package let senderHandle: String
        package let effect: String
        package let receiverHandle: String
        /// The Swift name of the receiver's action case.
        package let action: String
        /// The explicit `Model.Action.Delivery` qualifier of a payload reference.
        package let actionOwner: PairedSpecificationSyntax.Delivery.ActionOwner?
        package let actionExpression: MemberAccessExprSyntax
        package let unaccepted: PairedMachines.Unaccepted
        package let call: FunctionCallExprSyntax
    }

    /// One `Passthrough(\.member, .name)` or `Passthrough(\.member, .name, as: "publicName")` statement. Only Swift
    /// knows whether `name` is an action or an effect of the member.
    package struct Passthrough {
        package let memberHandle: String
        /// The member's action or effect.
        package let name: String
        /// The name of the system's action or effect: `name`, or the `as:` string.
        package let publicName: String
        package let call: FunctionCallExprSyntax
    }

    /// One `Ignored(\.member, .a, .b)` statement: effects of the member that the system drops.
    package struct Ignored {
        package let memberHandle: String
        package let effects: [String]
        package let call: FunctionCallExprSyntax
    }

    package static func isWiring(_ variable: VariableDeclSyntax) -> Bool {
        StructModelSyntax.attribute(named: "Wiring", in: variable.attributes) != nil
    }

    /// Whether `declaration` is a system: it has a `@Wiring` property.
    package static func recognizes(_ declaration: some DeclGroupSyntax) -> Bool {
        declaration.memberBlock.members.contains { $0.decl.as(VariableDeclSyntax.self).map(isWiring) == true }
    }

    private static func claimKind(_ variable: VariableDeclSyntax) -> System.ClaimKind? {
        if StructModelSyntax.attribute(named: "Invariant", in: variable.attributes) != nil { return .invariant }
        if StructModelSyntax.attribute(named: "Reachable", in: variable.attributes) != nil { return .reachable }
        if StructModelSyntax.attribute(named: "Temporal", in: variable.attributes) != nil { return .temporal }
        return nil
    }

    /// The names `@TLAModel` declares in a system. A member's type with one of them would be hidden by it.
    private static let generatedNames: Set<String> = [
        "Action", "Property", "Model", "Machine", "Interleaving", "_SwiftTLASystem", "SystemActions"
    ]

    /// The names of the checks every system with wires has.
    package static let builtInCheckNames: Set<String> = [PairedMachines.overfillCheckName, PairedMachines.unacceptedCheckName]

    private static let shapeMessage = "A system declares only its member models as `private(set) var name = Model()`, "
        + "one @Wiring property, and @Invariant, @Reachable and @Temporal claims that read the members."

    /// The system written in `declaration`, or nil when it has no `@Wiring` property.
    package static func read(_ declaration: some DeclGroupSyntax) throws -> System? {
        guard recognizes(declaration) else { return nil }
        guard let system = declaration.as(StructDeclSyntax.self) else {
            throw SourceParseDiagnostic(message: "Declare a system as a struct holding its models.", source: declaration)
        }
        var members: [System.Member] = [], claims: [System.Claim] = [], wirings: [VariableDeclSyntax] = []
        for item in system.memberBlock.members {
            if item.decl.is(StructDeclSyntax.self) || item.decl.is(EnumDeclSyntax.self) || item.decl.is(TypeAliasDeclSyntax.self) {
                continue
            }
            if item.decl.is(FunctionDeclSyntax.self) || item.decl.is(InitializerDeclSyntax.self)
                || item.decl.is(SubscriptDeclSyntax.self) {
                throw SourceParseDiagnostic(message: "A system has no actions or methods of its own. " + shapeMessage,
                    source: item.decl)
            }
            guard let variable = item.decl.as(VariableDeclSyntax.self), variable.bindings.count == 1,
                  let binding = variable.bindings.first,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName else {
                throw SourceParseDiagnostic(message: shapeMessage, source: item.decl)
            }
            if isWiring(variable) {
                wirings.append(variable)
                continue
            }
            if let kind = claimKind(variable) {
                guard let body = singleExpression(binding) else {
                    throw SourceParseDiagnostic(message: "Write the claim '\(name)' as one expression over the members.",
                        source: variable)
                }
                claims.append(.init(kind: kind, name: name, body: body, declaration: variable))
                continue
            }
            members.append(try member(variable, binding: binding, name: name, in: system))
        }
        guard let wiring = wirings.first, !members.isEmpty else {
            throw SourceParseDiagnostic(message: shapeMessage, source: system.name)
        }
        // The system's own claims and its built-in checks share one property type. Swift keeps a claim's name apart
        // from the roles: both are properties of the system.
        for claim in claims where builtInCheckNames.contains(claim.name) {
            throw SourceParseDiagnostic(message: "Give the claim '\(claim.name)' a name that is not a built-in check "
                + "(\(builtInCheckNames.sorted().joined(separator: ", "))).", source: claim.declaration)
        }
        guard wirings.count == 1 else {
            throw SourceParseDiagnostic(message: "Declare one @Wiring property in a system.", source: wirings[1])
        }
        guard let binding = wiring.bindings.first, case .getter(let statements)? = binding.accessorBlock?.accessors else {
            throw SourceParseDiagnostic(message: "Write the wiring as the body of `@Wiring var wires: Wires<Self> { ... }`.",
                source: wiring)
        }
        let handles = Set(members.map(\.handle))
        let qualifiers: Set<String> = ["Self", system.name.sourceIdentifierName]
        var wires: [Wire] = [], passthroughs: [Passthrough] = [], ignored: [Ignored] = []
        for statement in statements {
            guard case .expr(let expression) = statement.item, let call = expression.as(FunctionCallExprSyntax.self) else {
                throw SourceParseDiagnostic(message: lineMessage, source: statement)
            }
            switch call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text {
            case "Wire": wires.append(try wire(call, handles: handles, qualifiers: qualifiers))
            case "Passthrough": passthroughs.append(try passthrough(call, handles: handles, qualifiers: qualifiers))
            case "Ignored": ignored.append(try ignoredEffects(call, handles: handles, qualifiers: qualifiers))
            default: throw SourceParseDiagnostic(message: lineMessage, source: statement)
            }
        }
        if let wire = wires.first(where: { $0.actionOwner.map { generatedNames.contains($0.model) } == true }),
           let owner = wire.actionOwner {
            throw SourceParseDiagnostic(message: "Rename the model '\(owner.model)': a system declares its own '\(owner.model)'.",
                source: wire.actionExpression)
        }
        var wired: Set<String> = []
        for wire in wires where !wired.insert(wire.senderHandle + "." + wire.effect).inserted {
            throw SourceParseDiagnostic(message: "An effect has at most one wire: '\(wire.senderHandle).\(wire.effect)' "
                + "is already wired.", source: wire.call)
        }
        // Every effect is named in exactly one line. A passthrough may name an action; naming it twice is an error too.
        var named = wired
        for line in passthroughs where !named.insert(line.memberHandle + "." + line.name).inserted {
            throw SourceParseDiagnostic(message: "'\(line.memberHandle).\(line.name)' is already named in the wiring. "
                + "Name each effect in one Wire, Passthrough or Ignored line, and pass each action through once.",
                source: line.call)
        }
        for line in ignored {
            for effect in line.effects where !named.insert(line.memberHandle + "." + effect).inserted {
                throw SourceParseDiagnostic(message: "'\(line.memberHandle).\(effect)' is already named in the wiring. "
                    + "Name each effect in one Wire, Passthrough or Ignored line.", source: line.call)
            }
        }
        // The public names share the system's `Action` with the deliveries.
        var publicNames = Set(wires.flatMap { wire in
            [PairedMachines.deliveryStepName(from: wire.senderHandle, effect: wire.effect)]
                + (wire.unaccepted == .discard ? [PairedMachines.discardStepName(from: wire.senderHandle, effect: wire.effect)] : [])
        })
        publicNames.formUnion(members.map { insideCaseName($0.handle) })
        for line in passthroughs where !publicNames.insert(line.publicName).inserted
            || !publicNames.insert(inputCaseName(line.publicName)).inserted {
            throw SourceParseDiagnostic(message: "The name '\(line.publicName)' is used twice in '\(system.name.text)'. "
                + "Give the passthrough another name with as: \"name\".", source: line.call)
        }
        return System(members: members, wires: wires, passthroughs: passthroughs, ignored: ignored, claims: claims,
            source: Syntax(wiring))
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
                               in system: StructDeclSyntax) throws -> System.Member {
        let notState = "'\(name)' is not a member model. A system has no state of its own; "
            + "its stored properties are its member models."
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
        guard let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let typeName = typeSpelling(call.calledExpression) else {
            throw SourceParseDiagnostic(message: notState + " " + shapeMessage, source: variable)
        }
        if let root = typeName.split(separator: ".").first, generatedNames.contains(String(root)) {
            throw SourceParseDiagnostic(message: "Rename the model '\(typeName)': a system declares its own '\(root)'.",
                source: variable)
        }
        if let annotation = binding.typeAnnotation?.type, annotation.trimmedDescription != typeName {
            throw SourceParseDiagnostic(message: "Give the member '\(name)' one model type.", source: variable)
        }
        guard variable.bindingSpecifier.tokenKind == .keyword(.var), variable.modifiers.contains(where: {
            ["private", "fileprivate"].contains($0.name.text) && $0.detail?.detail.text == "set"
        }) else {
            throw SourceParseDiagnostic(message: "Declare the member as `private(set) var \(name) = \(typeName)()`: "
                + "only the system's checked steps change a member.", source: variable)
        }
        // A model declared inside the system is visible here. Swift rejects the same members declared elsewhere,
        // because they are not `SystemMemberModel`s. A wired model is a member like any other.
        if let model = system.memberBlock.members.lazy.compactMap({ $0.decl.as(StructDeclSyntax.self) })
            .first(where: { $0.name.sourceIdentifierName == typeName }), !recognizes(model) {
            let hasProcess = model.memberBlock.members.contains { item in
                item.decl.as(FunctionDeclSyntax.self).map {
                    StructModelSyntax.attribute(named: "Process", in: $0.attributes) != nil
                } == true
            }
            if hasProcess {
                throw SourceParseDiagnostic(message: "A member with a @Process is not supported in a system yet. "
                    + "A member of a system takes independent @Action steps.", source: variable)
            }
        }
        return .init(handle: name, typeName: typeName, site: Syntax(variable))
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
            guard let literal = arguments[2].expression.as(StringLiteralExprSyntax.self),
                  let value = literal.representedLiteralValue else {
                throw SourceParseDiagnostic(message: "Give the new name as a string literal: as: \"name\".", source: arguments[2])
            }
            guard isIdentifier(value) else {
                throw SourceParseDiagnostic(message: "'\(value)' is not a valid Swift identifier. "
                    + "Give the passthrough a name that Swift accepts as an action or effect name.", source: arguments[2])
            }
            publicName = value
        }
        return Passthrough(memberHandle: member, name: name, publicName: publicName, call: call)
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

    private static func wire(_ call: FunctionCallExprSyntax, handles: Set<String>, qualifiers: Set<String>) throws -> Wire {
        let form = "Wire(\\.sender, .effect, to: \\.receiver, .action)"
        let arguments = Array(call.arguments)
        if let lossy = arguments.first(where: { $0.label?.text == "lossy" }) {
            throw SourceParseDiagnostic(message: "Lossy wires are not supported yet: a wire delivers every message.",
                source: lossy)
        }
        guard arguments.count == 4 || arguments.count == 5, arguments[0].label == nil, arguments[1].label == nil,
              arguments[2].label?.text == "to", arguments[3].label == nil,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw SourceParseDiagnostic(message: "Write a wire as \(form).", source: call)
        }
        guard let sender = keyPathMember(arguments[0].expression, qualifiers: qualifiers), handles.contains(sender) else {
            throw SourceParseDiagnostic(message: "Name the sending member with a key path to it: \\.member.", source: arguments[0])
        }
        guard let receiver = keyPathMember(arguments[2].expression, qualifiers: qualifiers), handles.contains(receiver) else {
            throw SourceParseDiagnostic(message: "Name the receiving member with a key path to it: \\.member.",
                source: arguments[2])
        }
        guard let effect = arguments[1].expression.as(MemberAccessExprSyntax.self), effect.base == nil,
              effect.declName.argumentNames == nil else {
            throw SourceParseDiagnostic(message: "Name the effect of '\(sender)' as .name.", source: arguments[1])
        }
        guard let action = arguments[3].expression.as(MemberAccessExprSyntax.self), action.declName.argumentNames == nil else {
            throw SourceParseDiagnostic(message: "Name the receiver's action as .name, or as Model.Action.Delivery.name "
                + "when it takes the effect's values.", source: arguments[3])
        }
        var owner: PairedSpecificationSyntax.Delivery.ActionOwner?
        if let base = action.base {
            guard let delivery = base.as(MemberAccessExprSyntax.self), delivery.declName.baseName.sourceIdentifierName == "Delivery",
                  let actionType = delivery.base?.as(MemberAccessExprSyntax.self),
                  let model = actionType.base?.as(DeclReferenceExprSyntax.self) else {
                throw SourceParseDiagnostic(message: "Name the payload action as Receiver.Action.Delivery.name.", source: arguments[3])
            }
            owner = .init(model: model.baseName.sourceIdentifierName,
                actionType: actionType.declName.baseName.sourceIdentifierName)
        }
        var unaccepted = PairedMachines.Unaccepted.wait
        if arguments.count == 5 {
            guard arguments[4].label?.text == "unaccepted", let policy = arguments[4].expression.as(MemberAccessExprSyntax.self),
                  policy.base == nil else {
                throw SourceParseDiagnostic(message: "Write unaccepted: .discard, .fail or .wait, or leave it out to wait.",
                    source: arguments[4])
            }
            switch policy.declName.baseName.text {
            case "discard": unaccepted = .discard
            case "fail": unaccepted = .fail
            case "wait": unaccepted = .wait
            default:
                throw SourceParseDiagnostic(message: "Write unaccepted: .discard, .fail or .wait, or leave it out to wait.",
                    source: arguments[4])
            }
        }
        return Wire(senderHandle: sender, effect: effect.declName.baseName.sourceIdentifierName, receiverHandle: receiver,
            action: action.declName.baseName.sourceIdentifierName, actionOwner: owner, actionExpression: action,
            unaccepted: unaccepted, call: call)
    }
}
