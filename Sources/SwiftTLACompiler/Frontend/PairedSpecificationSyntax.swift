import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

/// Reads the two model names, role bindings and authored body of a pair.
package enum PairedSpecificationSyntax {
    package struct Specification {
        /// The Swift names of the two nested models, in the order written.
        package let first: String
        package let second: String
        /// The local names for the two machines and for the link between them.
        package let firstHandle: String
        package let secondHandle: String
        package let linkHandle: String
        /// The number of messages one queue holds, when the author supplies a capacity.
        package let capacity: Int?
        package let statements: CodeBlockItemListSyntax
        package let source: Syntax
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

    package static func find(in members: MemberBlockItemListSyntax) throws -> Specification? {
        let methods = members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter { method in
            method.name.text == "pair" && method.attributes.contains { element in
                guard let attribute = element.as(AttributeSyntax.self) else { return false }
                return pairType(attribute.attributeName, named: "PairBuilder")?.count == 0
            }
        }
        guard let method = methods.first else { return nil }
        guard methods.count == 1 else {
            throw SourceParseDiagnostic(message: "Declare one pair in this model.", source: methods.last ?? method)
        }
        return try specification(of: method, capacity: queueCapacity(in: members))
    }

    private static func queueCapacity(in members: MemberBlockItemListSyntax) throws -> Int? {
        let declarations = members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.filter { declaration in
            declaration.bindings.contains {
                $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName == "queueCapacity"
            }
        }
        guard let declaration = declarations.first else { return nil }
        guard declarations.count == 1, declaration.bindings.count == 1,
              declaration.bindingSpecifier.tokenKind == .keyword(.let),
              declaration.modifiers.contains(where: { $0.name.text == "static" }),
              let value = declaration.bindings.first?.initializer?.value,
              let capacity = SourceIntegerLiteral.value(value), capacity >= 1 else {
            throw SourceParseDiagnostic(message: "Give the queue size as a positive integer literal: static let queueCapacity = 2.",
                source: declaration)
        }
        return capacity
    }

    private static func specification(of method: FunctionDeclSyntax, capacity: Int?) throws -> Specification {
        let parameters = Array(method.signature.parameterClause.parameters)
        guard method.modifiers.contains(where: { $0.name.text == "static" }),
              method.genericParameterClause == nil, method.genericWhereClause == nil,
              method.signature.effectSpecifiers == nil, parameters.count == 3,
              parameters.allSatisfy({ $0.defaultValue == nil && $0.ellipsis == nil }),
              let first = pairedMemberType(parameters[0].type),
              let second = pairedMemberType(parameters[1].type), first != second,
              pairType(parameters[2].type, named: "PairLink")?.count == 0,
              let result = method.signature.returnClause?.type.as(ArrayTypeSyntax.self),
              let element = result.element.as(SomeOrAnyTypeSyntax.self), element.someOrAnySpecifier.text == "any",
              pairType(element.constraint, named: "PairComponent")?.count == 0,
              let body = method.body else {
            throw SourceParseDiagnostic(message: "Write @PairBuilder static func pair(first: MachineInPair<First>, "
                + "second: MachineInPair<Second>, link: PairLink) -> [any PairComponent].", source: method)
        }
        let handles = parameters.map { ($0.secondName ?? $0.firstName).sourceIdentifierName }
        guard Set(handles).count == 3, !handles.contains("_") else {
            throw SourceParseDiagnostic(message: "Give the two machines and the link distinct parameter names.", source: method)
        }
        return Specification(first: first, second: second, firstHandle: handles[0], secondHandle: handles[1],
            linkHandle: handles[2], capacity: capacity, statements: body.statements, source: Syntax(method))
    }

    private static func pairedMemberType(_ type: TypeSyntax) -> String? {
        guard let arguments = pairType(type, named: "MachineInPair"), arguments.count == 1,
              let member = arguments.first?.argument.as(IdentifierTypeSyntax.self), member.genericArgumentClause == nil else { return nil }
        return member.name.sourceIdentifierName
    }

    /// Reads public pair types with their optional SwiftTLA qualification.
    private static func pairType(_ type: TypeSyntax, named name: String) -> GenericArgumentListSyntax? {
        let arguments: GenericArgumentClauseSyntax?
        if let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.text == name {
            arguments = identifier.genericArgumentClause
        } else if let member = type.as(MemberTypeSyntax.self), member.name.text == name,
                  let module = member.baseType.as(IdentifierTypeSyntax.self), module.name.text == "SwiftTLA",
                  module.genericArgumentClause == nil {
            arguments = member.genericArgumentClause
        } else {
            return nil
        }
        return arguments?.arguments ?? GenericArgumentListSyntax([])
    }

    /// Each model is nested in the pair, where the model macro can read its declaration.
    package static func nestedModel(named name: String, in members: MemberBlockItemListSyntax, pair: String,
                                    at site: Syntax) throws -> StructDeclSyntax {
        for item in members {
            guard let model = item.decl.as(StructDeclSyntax.self), model.name.sourceIdentifierName == name else { continue }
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
        throw SourceParseDiagnostic(
            message: "Declare the model '\(name)' inside '\(pair)'. The pair reads the two models from its own declaration.",
            source: site)
    }

    /// Whether a statement of the pair's body is a `Deliver` call.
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
