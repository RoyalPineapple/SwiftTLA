import TLAPlusParser
import TLAPlusSyntax
import SwiftTLA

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

    /// The directive line, checked by TLC's configuration grammar.
    func directive() throws -> String {
        let line: String
        switch self {
        case .constant(let name, let value):
            line = "CONSTANT \(name) = \(try value.configurationLiteral())"
        case .replacement(let name, let module, let target):
            // `]_` would read as one token.
            let qualifier = module.map { "[\($0)]" + (target.hasPrefix("_") ? " " : "") } ?? ""
            line = "CONSTANT \(name) <- \(qualifier)\(target)"
        case .constraint(let name):
            line = "CONSTRAINT \(name)"
        case .actionConstraint(let name):
            line = "ACTION_CONSTRAINT \(name)"
        case .external(let line):
            return line
        }
        return try TLCConfiguration.checkedDirective(line)
    }
}

private extension TLAValue {
    func configurationLiteral() throws -> String {
        switch self {
        case .int(let n): return String(n)
        case .bool(let value): return value ? "TRUE" : "FALSE"
        case .string(let value): return Self.stringSyntax(value).description
        case .constant(let name): return name
        case .set(let values):
            let elements = try values.map { try $0.configurationLiteral() }
            return "{\(elements.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.joined(separator: ", "))}"
        case .record, .tuple, .function:
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering, path: "TLC configuration",
                expected: "a configuration literal", actual: description,
                nextSafeAction: "Lift the composite value into a module definition.")
        }
    }
}
