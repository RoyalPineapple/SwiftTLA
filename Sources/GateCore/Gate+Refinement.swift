import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    static func refinementTarget(_ type: TypeSyntax) -> String? {
        if let simple = type.as(IdentifierTypeSyntax.self), simple.genericArgumentClause == nil { return simple.name.text }
        guard let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
              let owner = refinementTarget(member.baseType) else { return nil }
        return owner + "." + member.name.text
    }

    /// The attached macro sees one declaration, and the module gate sees the target as well.
    /// Both read a direct call to the declared target, with one label for each supplied value.
    package static func refinementInitializer(result: TypeSyntax, expression: ExprSyntax) -> FunctionCallExprSyntax? {
        guard let target = refinementTarget(result),
              let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.trimmedDescription == target,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.allSatisfy({ $0.label != nil }) else { return nil }
        return call
    }

    /// The public fields and hidden control state of a held machine travel together.
    /// Both readers use the same reference even with parentheses or an explicit self.
    package static func refinementMember(_ expression: ExprSyntax) -> String? {
        var value = expression
        while let tuple = value.as(TupleExprSyntax.self), tuple.elements.count == 1,
            let only = tuple.elements.first, only.label == nil {
            value = only.expression
        }
        let name: TokenSyntax
        if let reference = value.as(DeclReferenceExprSyntax.self) {
            name = reference.baseName
        } else if let access = value.as(MemberAccessExprSyntax.self), access.base?.trimmedDescription == "self" {
            name = access.declName.baseName
        } else { return nil }
        return name.identifier?.name ?? name.text
    }

    /// Systems run the authored getter. Only the single-machine emitter replaces
    /// formalProjection with a conversion, so never execute the placeholder in a system.
    package static func systemProjection(in call: FunctionCallExprSyntax) -> (ExprSyntax, String)? {
        for token in call.arguments.tokens(viewMode: .sourceAccurate) where token.text == "formalProjection" {
            guard let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { continue }
            let callee = reference.parent?.as(MemberAccessExprSyntax.self).map(ExprSyntax.init) ?? ExprSyntax(reference)
            if let invocation = callee.parent?.as(FunctionCallExprSyntax.self),
                invocation.calledExpression.id == callee.id, ["formalProjection", "SwiftTLA.formalProjection"].contains(callee.trimmedDescription) {
                return (callee, "A refinement on a model with members must pass Swift values directly. Remove `formalProjection`.")
            }
        }
        return nil
    }

    /// A projected value is written in the source model's types. The receiving field
    /// determines the type of the conversion.
    package static func refinementArgument(_ expression: ExprSyntax) -> (ExprSyntax, Bool)? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              ["formalProjection", "SwiftTLA.formalProjection"].contains(call.calledExpression.trimmedDescription)
        else { return (expression, false) }
        guard call.arguments.count == 1, let first = call.arguments.first,
              first.label == nil, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        return (first.expression, true)
    }
}

extension ExprReader {
    /// Resolve formal labels through the target's actual position cases. A lookup of an
    /// unknown label has the same definedness obligation as an ordinary dictionary read.
    func mappedPositions(_ expression: ExprSyntax, to type: ModelType, scope: inout Scope) throws(Refusal) -> Expr {
        guard case .dictionary(let key, .enumeration(let positions)) = type,
              let (source, projected) = Gate.refinementArgument(expression), projected else {
            throw refuse(expression, "Map each process to a step label with `position: SwiftTLA.formalProjection(labels)`.")
        }
        let labels = try read(source, &scope)
        guard labels.type.mapTypes?.key == key, labels.type.mapTypes?.value == .string else {
            throw refuse(expression, "Supply one step label for each process in the simpler model.")
        }
        let at = span(expression)
        return try scope.block { scope throws(Refusal) in
            let id = scope.bind("processID", key, at: at)
            return try malformed(expression) { () throws(Expr.Malformed) in
                var entries: [(key: Expr, value: Expr)] = []
                for (index, item) in positions.cases.enumerated() {
                    entries.append((.string(item.text, at: at), try .enumCase(positions, index, at: at)))
                }
                let table = try Expr.dictionaryLiteral(entries, key: .string, value: .enumeration(positions), at: at)
                let keys = try Expr.apply(.dictKeys, [labels], at: at)
                let label = try Expr.apply(.dictValue, [labels, .local(id, key, at: at)], at: at)
                let position = try Expr.apply(.dictValue, [table, label], at: at)
                return try .dictionaryFrom(id, over: keys, value: position, at: at)
            }
        }
    }
}
