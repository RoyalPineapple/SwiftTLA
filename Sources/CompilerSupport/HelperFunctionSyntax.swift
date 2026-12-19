import SwiftSyntax
import SwiftSyntaxBuilder

/// Swift syntax shared by the library declaration and model helper expansions.
package enum HelperFunctionSyntax {
    /// The static functions declared directly in a model or library, in declaration order.
    package static func staticFunctions(in members: MemberBlockItemListSyntax) -> [FunctionDeclSyntax] {
        members.compactMap { member in
            guard let function = member.decl.as(FunctionDeclSyntax.self),
                  function.modifiers.contains(where: { $0.name.text == "static" }) else { return nil }
            return function
        }
    }

    /// The function type of a closure parameter, without attributes such as `@escaping`.
    package static func closureType(_ type: TypeSyntax) -> FunctionTypeSyntax? {
        if let attributed = type.as(AttributedTypeSyntax.self) { return closureType(attributed.baseType) }
        if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first {
            return closureType(only.type)
        }
        return type.as(FunctionTypeSyntax.self)
    }

    package static func modelExpressionOverload(_ function: FunctionDeclSyntax, library: String? = nil) -> DeclSyntax? {
        let name = function.name.sourceIdentifierName
        guard let result = function.signature.returnClause?.type.trimmedDescription,
              function.signature.effectSpecifiers == nil else { return nil }
        var generics = function.genericParameterClause?.parameters.map { parameter -> String in
            let inherited = parameter.inheritedType.map { $0.trimmedDescription + " & " } ?? ""
            return "\(parameter.name.text): \(inherited)SwiftTLA.TLAValueType"
        } ?? []
        var parameters: [String] = []
        var arguments: [String] = []
        for (position, parameter) in function.signature.parameterClause.parameters.enumerated() {
            guard parameter.ellipsis == nil, parameter.defaultValue == nil,
                  !parameter.type.is(AttributedTypeSyntax.self) || closureType(parameter.type) != nil else { return nil }
            let local = (parameter.secondName ?? parameter.firstName).text
            let spelling = parameter.secondName == nil ? parameter.firstName.text : "\(parameter.firstName.text) \(local)"
            guard let closure = closureType(parameter.type) else {
                parameters.append("\(spelling): some SwiftTLA.TypedExpression<\(parameter.type.trimmedDescription)>")
                arguments.append(".value(\(local).stateExpr)")
                continue
            }
            let resultType = "__HelperResult\(position)"
            generics.append("\(resultType): SwiftTLA.TypedExpression<\(closure.returnClause.type.trimmedDescription)>")
            let inputs = closure.parameters.map { "SwiftTLA.Expr<\($0.type.trimmedDescription)>" }
            parameters.append("\(spelling): (\(inputs.joined(separator: ", "))) -> \(resultType)")
            let binders = (0..<closure.parameters.count).map { "\"__\(name)_\(local)_\($0)\"" }
            let values = zip(binders, closure.parameters).map { binder, input in
                "SwiftTLA.Expr<\(input.type.trimmedDescription)>(SwiftTLA.StateExpr.variable(\(binder)))"
            }
            arguments.append(".operator(.lambda(SwiftTLA.FormalLambda(parameters: [\(binders.joined(separator: ", "))], "
                + "body: \(local)(\(values.joined(separator: ", "))).stateExpr)))")
        }
        let genericClause = generics.isEmpty ? "" : "<\(generics.joined(separator: ", "))>"
        let whereClause = function.genericWhereClause.map { " " + $0.trimmedDescription } ?? ""
        let access = library == nil ? "" : function.modifiers.first(where: { ["public", "package"].contains($0.name.text) })
            .map { $0.name.text + " " } ?? ""
        let header = "\(access)static func \(name)\(genericClause)(\(parameters.joined(separator: ", "))) -> SwiftTLA.Expr<\(result)>\(whereClause)"
        let formalName = library.map { "\($0)!\(name)" } ?? name
        let call = "SwiftTLA.StateExpr.operatorApplication(.reference(\(String(reflecting: formalName)), "
            + "arity: \(function.signature.parameterClause.parameters.count)), [\(arguments.joined(separator: ", "))])"
        let overload: DeclSyntax = """
            @_disfavoredOverload
            \(raw: header) {
                SwiftTLA.Expr<\(raw: result)>(\(raw: call))
            }
            """
        return overload
    }
}
