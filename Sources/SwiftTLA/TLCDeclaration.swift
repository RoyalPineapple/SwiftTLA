import TLAPlusSyntax
import TLCSyntax

/// Keep generated bindings identifiable until composite values have been lifted into the module.
/// Only upstream reference files supply their own directive text.
package enum TLCDeclaration: Equatable, Sendable {
    case constant(String, TLAValue)
    case replacement(String, module: String?, target: String)
    case constraint(String)
    case actionConstraint(String)
    case external(String)

    var bindsConstant: Bool {
        switch self {
        case .constant, .replacement: true
        case .constraint, .actionConstraint, .external: false
        }
    }

    func directive() throws -> DirectiveSyntax {
        switch self {
        case .constant(let name, let value):
            let binding = try ConstantBindingSyntax(name: IdentifierSyntax(validating: name),
                value: value.configurationLiteral())
            return try DirectiveSyntax(.constant, bindings: [binding])
        case .replacement(let name, let module, let target):
            let binding = try ConstantBindingSyntax(name: IdentifierSyntax(validating: name),
                overrideModule: module, overrideTarget: target)
            return try DirectiveSyntax(.constant, bindings: [binding])
        case .constraint(let name):
            return try DirectiveSyntax(.constraint, values: [.init(identifier: name)])
        case .actionConstraint(let name):
            return try DirectiveSyntax(.actionConstraint, values: [.init(identifier: name)])
        case .external:
            throw ConfigurationSyntaxError.expectedDirective
        }
    }
}

private extension TLAValue {
    func configurationLiteral() throws -> ConfigValueSyntax {
        switch self {
        case .int(let n): return .init(integer: n)
        case .bool(let value): return .init(boolean: value)
        case .string(let value): return .init(string: FormalStringEncoding.encode(value))
        case .constant(let name): return try .init(identifier: name)
        case .set(let values):
            let elements = try values.map { try $0.configurationLiteral() }
            return .init(elements: orderedLiteralElements(elements))
        case .record, .tuple, .function:
            throw ConfigurationSyntaxError.expectedValue
        }
    }
}
