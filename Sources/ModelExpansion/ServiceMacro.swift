import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@Service var payments: any PaymentProcessor`: the property has only a getter, which the model never runs. Swift type-checks the
/// process's service calls against it; the machine runs each call as a step that asks the app's gateway.
public protocol ServiceExpansion: AccessorMacro {}

extension ServiceExpansion {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.initializer == nil, binding.accessorBlock == nil,
              let type = binding.typeAnnotation?.type, type.is(SomeOrAnyTypeSyntax.self) else {
            throw ServicePropertyError()
        }
        return ["get { SwiftTLA._serviceProperty() }"]
    }
}

struct ServicePropertyError: Error, CustomStringConvertible {
    var description: String {
        "A @Service property is `var name: any Protocol`, with a protocol the model declares, and no value: the app's "
            + "gateway answers its calls."
    }
}
