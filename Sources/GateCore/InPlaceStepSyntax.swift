import SwiftSyntax

/// Storage the sequential runner can release while the authored struct owns its buffers.
package enum InPlaceStepSyntax {
    /// The empty value of each state field declared with an array, set or dictionary type, by name.
    package static func emptyValues(of fields: [MemberBlockItemSyntax]) -> [String: String] {
        var values: [String: String] = [:]
        for field in fields {
            guard let binding = field.decl.as(VariableDeclSyntax.self)?.bindings.first,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.identifier?.name,
                  let type = binding.typeAnnotation?.type, let empty = emptyValue(of: type) else { continue }
            values[name] = empty
        }
        return values
    }

    private static func emptyValue(of type: TypeSyntax) -> String? {
        if type.is(ArrayTypeSyntax.self) { return "[]" }
        if type.is(DictionaryTypeSyntax.self) { return "[:]" }
        guard let named = type.as(IdentifierTypeSyntax.self), named.genericArgumentClause != nil else { return nil }
        switch named.name.text {
        case "Array", "Set": return "[]"
        case "Dictionary": return "[:]"
        default: return nil
        }
    }
}
