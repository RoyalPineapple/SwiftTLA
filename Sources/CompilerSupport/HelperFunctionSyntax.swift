import SwiftSyntax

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
}
