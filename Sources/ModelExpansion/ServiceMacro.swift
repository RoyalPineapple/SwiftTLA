import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Swift type-checks awaited calls against the declared service protocol.
/// An in-place request uses the model's binding to ask the app's gateway
/// or to enumerate the protocol's replies during checking.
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
        return ["""
            _read {
                yield _swiftTLAConnected_\(raw: name) ?? SwiftTLA._serviceProperty()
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
