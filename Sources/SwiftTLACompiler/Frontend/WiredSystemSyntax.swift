import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

/// Reads the members, the wires and the claims of a system: a `@TLAModel` struct with one `@Wiring` property.
///
/// A system has no state and no actions of its own. Its stored properties are models declared inside it, because a
/// macro reads only the declaration it is attached to. Its claims read the members' state.
package enum WiredSystemSyntax {
    package struct System {
        package struct Member {
            /// The stored property: the member's role.
            package let handle: String
            /// The nested model's Swift name.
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
        guard let wiring = wirings.first else {
            throw SourceParseDiagnostic(message: shapeMessage, source: system.name)
        }
        guard wirings.count == 1 else {
            throw SourceParseDiagnostic(message: "Declare one @Wiring property in a system.", source: wirings[1])
        }
        guard let binding = wiring.bindings.first, case .getter(let statements)? = binding.accessorBlock?.accessors else {
            throw SourceParseDiagnostic(message: "Write the wires as the body of `@Wiring var wires: Wires<Self> { ... }`.",
                source: wiring)
        }
        let handles = Set(members.map(\.handle))
        let qualifiers: Set<String> = ["Self", system.name.sourceIdentifierName]
        let wires = try statements.map { try wire($0, handles: handles, qualifiers: qualifiers) }
        return System(members: members, wires: wires, claims: claims, source: Syntax(wiring))
    }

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

    /// A stored property that holds one nested model.
    private static func member(_ variable: VariableDeclSyntax, binding: PatternBindingSyntax, name: String,
                               in system: StructDeclSyntax) throws -> System.Member {
        let notState = "'\(name)' is not a member model. A system has no state of its own; "
            + "its stored properties are models declared inside it."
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
        var typeName = binding.typeAnnotation?.type.as(IdentifierTypeSyntax.self)
            .flatMap { $0.genericArgumentClause == nil ? $0.name.sourceIdentifierName : nil }
        if let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let called = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName {
            guard typeName == nil || typeName == called else {
                throw SourceParseDiagnostic(message: "Give the member '\(name)' one model type.", source: variable)
            }
            typeName = called
        } else if binding.initializer != nil {
            throw SourceParseDiagnostic(message: notState, source: variable)
        }
        guard let typeName, let model = system.memberBlock.members.lazy.compactMap({ $0.decl.as(StructDeclSyntax.self) })
            .first(where: { $0.name.sourceIdentifierName == typeName }) else {
            if let typeName, binding.initializer != nil {
                throw SourceParseDiagnostic(message: "Declare the model '\(typeName)' inside '\(system.name.text)'. "
                    + "A macro reads only the declaration it is attached to, so a system's models are nested in it.",
                    source: variable)
            }
            throw SourceParseDiagnostic(message: notState, source: variable)
        }
        guard variable.bindingSpecifier.tokenKind == .keyword(.var), variable.modifiers.contains(where: {
            ["private", "fileprivate"].contains($0.name.text) && $0.detail?.detail.text == "set"
        }) else {
            throw SourceParseDiagnostic(message: "Declare the member as `private(set) var \(name) = \(typeName)()`: "
                + "only the system's checked steps change a member.", source: variable)
        }
        if recognizes(model) {
            throw SourceParseDiagnostic(message: "A system as a member of a system is not supported yet.", source: variable)
        }
        let hasProcess = model.memberBlock.members.contains { item in
            item.decl.as(FunctionDeclSyntax.self).map {
                StructModelSyntax.attribute(named: "Process", in: $0.attributes) != nil
            } == true
        }
        if hasProcess {
            throw SourceParseDiagnostic(message: "A member with a @Process is not supported in a system yet. "
                + "A member of a system takes independent @Action steps.", source: variable)
        }
        return .init(handle: name, typeName: typeName, site: Syntax(variable))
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

    private static func wire(_ item: CodeBlockItemSyntax, handles: Set<String>, qualifiers: Set<String>) throws -> Wire {
        let form = "Wire(\\.sender, .effect, to: \\.receiver, .action)"
        guard case .expr(let expression) = item.item, let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Wire" else {
            throw SourceParseDiagnostic(message: "Write each wire of a system as \(form).", source: item)
        }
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
