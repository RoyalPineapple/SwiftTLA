import SwiftSyntax
import SwiftTLACheckedModel

extension ModelReader {
    struct PayloadBinding: Hashable {
        let declaration: SyntaxIdentifier
        let arguments: [ModelType]
    }

    /// The child is declared in the holder's library. Its parameters are actual
    /// types from this binding, including the owner's nested records and enums.
    func payloadMember(
        _ name: String, clause: GenericArgumentClauseSyntax, in expressions: ExprReader,
        cache: inout [PayloadBinding: Member]
    ) throws(Refusal) -> Member {
        guard let template = templates[name], let origin = declarationFiles[template.declaration.root.id],
              template.header.modelParameters.isEmpty, template.header.keyParameters.isEmpty,
              clause.arguments.count == template.header.valueParameters.count else {
            throw expressions.refuse(clause, "Supply the payload types of a visible generic model from the declaring module.")
        }
        let reader = TypeReader(expressions: expressions)
        var arguments: [ModelType] = []
        for element in clause.arguments {
            guard case .type(let type) = element.argument else {
                throw expressions.refuse(element, "A payload must be a model value type.")
            }
            arguments.append(try reader.read(type))
        }
        let key = PayloadBinding(declaration: template.declaration.id, arguments: arguments)
        if let member = cache[key] { return member }
        var child = ModelReader(file: origin, shared: shared, sharedStructs: sharedStructs)
        child.declarationFiles = declarationFiles
        child.imports = imports
        child.values = values
        child.copies = copies
        child.boundValues = Dictionary(uniqueKeysWithValues: zip(template.header.valueParameters, arguments))
        guard let result = child.read(template.declaration, header: template.header), child.refusals.isEmpty else {
            if let error = child.refusals.first { throw error }
            throw expressions.refuse(clause, "The supplied payload model could not be checked.")
        }
        guard result.member.requirements.isEmpty else {
            throw expressions.refuse(clause, "A supplied payload model needs all of its links bound.")
        }
        cache[key] = result.member
        return result.member
    }
}

extension ExprReader {
    /// Resolve only a bound model type. The caller budgets its own addressed reply.
    func outputPlan(_ access: MemberAccessExprSyntax, scope: inout Scope) throws(Refusal) -> Expr? {
        guard let call = access.base?.as(FunctionCallExprSyntax.self),
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "plan", method.declName.argumentNames == nil,
              let base = method.base?.as(DeclReferenceExprSyntax.self),
              let receiver = receivers[base.baseName.text], scope.reference(base.baseName.text, at: span(base)) == nil
        else { return nil }
        guard call.arguments.count == 1, let argument = call.arguments.first, argument.label?.text == "of",
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw refuse(call, "Request the plan for one typed input.")
        }
        let expected = ModelType.enumeration(receiver.requests)
        let input = try read(argument.expression, &scope, expecting: expected)
        guard input.type == expected else { throw refuse(argument.expression, "Use this receiver's input type.") }
        let at = span(access)
        var values: [Expr] = []
        for tag in receiver.requests.cases {
            guard let count = receiver.effects?.operations[tag.name]?.outputs, count < Int(Int32.max) else {
                throw refuse(call, "The output demand of '\(tag.name)' is unresolved or unbounded.")
            }
            values.append(.int(count, at: at))
        }
        guard !values.isEmpty else { throw refuse(call, "The receiver has no public actions.") }
        return try selecting(input, values: values, at: access, scope: &scope)
    }

    /// The spelling comes from the same bound output enum as the handler's payload.
    func outputName(_ call: FunctionCallExprSyntax, scope: inout Scope) throws(Refusal) -> Expr? {
        guard let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "_swiftTLAOutputName", method.declName.argumentNames == nil,
              let base = method.base?.as(DeclReferenceExprSyntax.self),
              receivers[base.baseName.text] != nil, scope.reference(base.baseName.text, at: span(base)) == nil else { return nil }
        guard call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              case .enumeration(let events)? = aliases[base.baseName.text + ".Output"], !events.cases.isEmpty else {
            throw refuse(call, "Request the case of one typed output.")
        }
        let expected = ModelType.enumeration(events)
        let output = try read(argument.expression, &scope, expecting: expected)
        guard output.type == expected else { throw refuse(argument.expression, "Use this receiver's output type.") }
        let values = events.cases.map { Expr.string($0.name, at: span(call)) }
        return try selecting(output, values: values, at: call, scope: &scope)
    }

    private func selecting(_ input: Expr, values: [Expr], at access: some SyntaxProtocol, scope: inout Scope) throws(Refusal) -> Expr {
        let at = span(access)
        let id = scope.block { $0.bind("plannedInput", input.type, at: at) }
        let request = Expr.local(id, input.type, at: at)
        var result: Expr?
        for (index, value) in values.enumerated().reversed() {
            if let other = result {
                do {
                    result = try .conditional(.isCase(request, index, at: at), value, other, at: at)
                } catch {
                    throw refuse(access, error.description)
                }
            } else {
                result = value
            }
        }
        guard let result else { throw refuse(access, "The receiver has no cases.") }
        return .binding(id, value: input, body: result, at: at)
    }
}
