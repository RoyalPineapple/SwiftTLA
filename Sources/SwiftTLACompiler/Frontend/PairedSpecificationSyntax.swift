import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

/// The syntax of a pair of machines: `#spec(running: A.self, B.self) { a, b, link in … }`.
package enum PairedSpecificationSyntax {
    package struct Specification {
        /// The Swift names of the two nested models, in the order written.
        package let first: String
        package let second: String
        /// The closure's names for the two machines and for the link between them.
        package let firstHandle: String
        package let secondHandle: String
        package let linkHandle: String
        /// The number of messages one queue holds, when the author wrote `capacity:`.
        package let capacity: Int?
        package let closure: ClosureExprSyntax
    }

    /// One `Deliver(sender.effects.effect, to: receiver, as: .action, unaccepted: .discard)` statement.
    package struct Delivery {
        package struct ActionOwner {
            package let model: String
            package let actionType: String
        }

        package let senderHandle: String
        package let effect: String
        package let receiverHandle: String
        /// The Swift name of the receiver's action case.
        package let action: String
        /// The explicit `Model.Action.Delivery` qualifier of a payload reference.
        package let actionOwner: ActionOwner?
        package let discardsUnaccepted: Bool
        package let actionExpression: MemberAccessExprSyntax
    }

    /// The pair's specification, or nil when `spec` is not written with `running:`.
    package static func find(in members: MemberBlockItemListSyntax) throws -> Specification? {
        let declarations = members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.filter {
            $0.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "spec" }
        }
        guard declarations.count == 1, let declaration = declarations.first, declaration.bindings.count == 1,
              let binding = declaration.bindings.first else { return nil }
        let expression = binding.initializer?.value ?? ModelSpecificationSyntax.singleGetterExpression(binding)
        guard let macro = expression?.as(MacroExpansionExprSyntax.self), macro.macroName.text == "spec",
              macro.arguments.first?.label?.text == "running" else { return nil }
        guard declaration.modifiers.contains(where: { $0.name.text == "static" }) else {
            throw SourceParseDiagnostic(message: "Declare the pair's spec as a static property.", source: declaration)
        }
        return try specification(of: macro)
    }

    /// Reads `#spec(running: First.self, Second.self[, capacity: n]) { first, second, link in … }`.
    package static func specification(of macro: some FreestandingMacroExpansionSyntax) throws -> Specification {
        func metatype(_ expression: ExprSyntax) -> String? {
            guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "self" else { return nil }
            return member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text
        }
        let arguments = Array(macro.arguments)
        guard arguments.count == 2 || arguments.count == 3, arguments[1].label == nil,
              let first = metatype(arguments[0].expression), let second = metatype(arguments[1].expression),
              first != second else {
            throw SourceParseDiagnostic(
                message: "Name two different nested models: #spec(running: First.self, Second.self) { first, second, link in … }.",
                source: macro)
        }
        var capacity: Int?
        if arguments.count == 3 {
            guard arguments[2].label?.text == "capacity", let value = SourceIntegerLiteral.value(arguments[2].expression),
                  value >= 1 else {
                throw SourceParseDiagnostic(message: "Give the queue size as a positive integer literal: capacity: 2.",
                    source: arguments[2])
            }
            capacity = value
        }
        guard let closure = macro.trailingClosure, macro.additionalTrailingClosures.isEmpty else {
            throw SourceParseDiagnostic(message: "Write the wires and the rules of the pair in one trailing closure.", source: macro)
        }
        let handles = ModelSpecificationSyntax.parameterNames(in: closure)
        guard handles.count == 3, Set(handles).count == 3, !handles.contains("_") else {
            throw SourceParseDiagnostic(message: "Name the two machines and the link: { first, second, link in … }.", source: closure)
        }
        return Specification(first: first, second: second, firstHandle: handles[0], secondHandle: handles[1],
            linkHandle: handles[2], capacity: capacity, closure: closure)
    }

    /// The model named in `running:`. It must be declared inside the pair, because a macro reads only the
    /// declaration it is attached to.
    package static func nestedModel(named name: String, in members: MemberBlockItemListSyntax, pair: String,
                                    at closure: ClosureExprSyntax) throws -> EnumDeclSyntax {
        if let model = members.compactMap({ $0.decl.as(EnumDeclSyntax.self) }).first(where: { $0.name.text == name }) {
            let isModel = model.attributes.contains {
                guard let type = $0.as(AttributeSyntax.self)?.attributeName else { return false }
                return type.as(IdentifierTypeSyntax.self)?.name.text == "TLAModel"
                    || type.as(MemberTypeSyntax.self)?.name.text == "TLAModel"
            }
            guard isModel else {
                throw SourceParseDiagnostic(message: "Mark '\(name)' with @TLAModel: a pair runs two models.", source: model.name)
            }
            return model
        }
        if members.contains(where: { $0.decl.as(StructDeclSyntax.self)?.name.text == name }) {
            throw SourceParseDiagnostic(message: "Declare '\(name)' as a case-less enum with @TLAModel: a machine in a pair has effects.",
                source: closure)
        }
        throw SourceParseDiagnostic(
            message: "Declare the model '\(name)' inside '\(pair)'. The pair reads the two models from its own declaration.",
            source: closure)
    }

    /// Whether a statement of the pair's closure is a `Deliver` call.
    package static func deliveryCall(_ item: CodeBlockItemSyntax) -> FunctionCallExprSyntax? {
        guard case .expr(let expression) = item.item, let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Deliver" else { return nil }
        return call
    }

    package static func delivery(_ call: FunctionCallExprSyntax, in specification: Specification) throws -> Delivery {
        let arguments = Array(call.arguments)
        let machines = [specification.firstHandle, specification.secondHandle]
        let form = "Deliver(sender.effects.effect, to: receiver, as: .action)"
        guard arguments.count == 3 || arguments.count == 4, arguments[0].label == nil, arguments[1].label?.text == "to",
              arguments[2].label?.text == "as", call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw SourceParseDiagnostic(message: "Write a wire as \(form).", source: call)
        }
        guard let effect = arguments[0].expression.as(MemberAccessExprSyntax.self),
              let effects = effect.base?.as(MemberAccessExprSyntax.self), effects.declName.baseName.text == "effects",
              let sender = effects.base?.as(DeclReferenceExprSyntax.self)?.baseName.text, machines.contains(sender) else {
            throw SourceParseDiagnostic(
                message: "Name the effect through its machine: \(machines[0]).effects.name or \(machines[1]).effects.name.",
                source: arguments[0])
        }
        guard let receiver = arguments[1].expression.as(DeclReferenceExprSyntax.self)?.baseName.text,
              machines.contains(receiver), receiver != sender else {
            throw SourceParseDiagnostic(message: "Deliver an effect of '\(sender)' to the other machine.", source: arguments[1])
        }
        guard let action = arguments[2].expression.as(MemberAccessExprSyntax.self), action.declName.argumentNames == nil else {
            throw SourceParseDiagnostic(message: "Name the receiver's action as an enum case: as: .name.", source: arguments[2])
        }
        var actionOwner: Delivery.ActionOwner?
        if let delivery = action.base?.as(MemberAccessExprSyntax.self), delivery.declName.baseName.sourceIdentifierName == "Delivery" {
            guard let actionType = delivery.base?.as(MemberAccessExprSyntax.self),
                  let model = actionType.base?.as(DeclReferenceExprSyntax.self) else {
                throw SourceParseDiagnostic(message: "Name the payload action as Receiver.Action.Delivery.name.", source: arguments[2])
            }
            actionOwner = .init(model: model.baseName.sourceIdentifierName, actionType: actionType.declName.baseName.sourceIdentifierName)
        }
        var discards = false
        if arguments.count == 4 {
            guard arguments[3].label?.text == "unaccepted",
                  let policy = arguments[3].expression.as(MemberAccessExprSyntax.self), policy.base == nil,
                  ["discard", "fail"].contains(policy.declName.baseName.text) else {
                throw SourceParseDiagnostic(message: "Write unaccepted: .discard, or leave the argument out to report the message.",
                    source: arguments[3])
            }
            discards = policy.declName.baseName.text == "discard"
        }
        return Delivery(senderHandle: sender, effect: effect.declName.baseName.sourceIdentifierName, receiverHandle: receiver,
            action: action.declName.baseName.sourceIdentifierName, actionOwner: actionOwner, discardsUnaccepted: discards,
            actionExpression: action)
    }
}
