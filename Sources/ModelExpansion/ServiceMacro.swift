import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@Service var payments: any PaymentProcessor`: the property has only a getter. Swift type-checks the process's awaited
/// calls against it, and the machine runs each as a step that asks the app's gateway. A request answered in place calls
/// the getter: the app's gateway, or in a check a value whose requests give every reply.
public protocol ServiceExpansion: AccessorMacro {}

extension ServiceExpansion {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.initializer == nil, binding.accessorBlock == nil,
              let type = binding.typeAnnotation?.type, type.is(SomeOrAnyTypeSyntax.self) else {
            throw ServicePropertyError()
        }
        guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { throw ServicePropertyError() }
        // The app's gateway: the one connected to the struct, else the run's (a struct rebuilt during the run). In a
        // check, every reply of each request answered in place.
        return ["""
            _read {
                // The gateway is lent to the call, not copied: a request costs what a call on a stored property costs.
                yield _swiftTLAGateway_\(raw: name)
            }
            """]
    }
}

struct ServicePropertyError: Error, CustomStringConvertible {
    var description: String {
        "A @Service property is `var name: any Protocol`, with a protocol the model declares, and no value: the app's "
            + "gateway answers its calls."
    }
}
