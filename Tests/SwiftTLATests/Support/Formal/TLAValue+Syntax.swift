import SwiftTLA
import TLAPlusSyntax
import TLAPlusSyntaxBuilder
import SwiftTLAFormalStrings

/// The TLA+ syntax tree of a value, for export and reports. `TLAValue.description` spells the same text without it.
extension TLAValue {
    /// Literal syntax using the value's names as supplied. The caller resolves model-value symbols before rendering.
    package var expressionSyntax: TLAPlusSyntax.ExprSyntax? { try? _tlaForm().expression }

    package func _tlaForm(_ depth: Int = 0) throws(TLASyntaxAssemblyError) -> TLAExpressionSource {
        switch self {
        case .int(let n): return .syntax(Self.integerSyntax(n))
        case .bool(let b): return .syntax(.boolean(b))
        case .string(let value): return .syntax(Self.stringSyntax(value))
        case .set(let values):
            return try .orderedSet(values.map { value throws(TLASyntaxAssemblyError) in try value._tlaForm(depth) })
        case .tuple(let values): return try .tuple(values.map { value throws(TLASyntaxAssemblyError) in try value._tlaForm(depth) })
        case .record(let record): return try Self._recordForm(record, depth: depth)
        case .function(let mapping): return try Self._functionForm(mapping, depth: depth)
        case .constant(let name): return try .reference(name)
        }
    }

    fileprivate static func _recordForm(_ record: TLARecord, depth: Int) throws(TLASyntaxAssemblyError) -> TLAExpressionSource {
        let names = record.fields.map(\.name)
        let values = try record.fields.map { field throws(TLASyntaxAssemblyError) in try field.value._tlaForm(depth).expression }
        if let literal = TLAExpressionSource.record(.literal, names: names, values: values) {
            return .syntax(literal)
        }
        guard Set(names).count == names.count else {
            throw TLASyntaxAssemblyError(spelling: "[\(names.joined(separator: ", "))]")
        }
        let entries = record.fields.map { (Self.string($0.name), $0.value) }
        return try _functionForm(Dictionary(uniqueKeysWithValues: entries), depth: depth)
    }

    fileprivate static func _functionForm(_ mapping: [Self: Self], depth: Int) throws(TLASyntaxAssemblyError) -> TLAExpressionSource {
        let entries = try mapping.sorted { $0.key < $1.key }.map { entry throws(TLASyntaxAssemblyError) in
            (key: try entry.key._tlaForm(depth + 1), value: try entry.value._tlaForm(depth + 1))
        }
        var name = "__tla_fn_\(depth)"
        while entries.contains(where: { $0.key.containsBinderSpelling(name) || $0.value.containsBinderSpelling(name) }) { name += "_" }
        let constantValue = Set(mapping.values).count == 1
        var template: TLASourceTemplate = "[\(raw: name) \\in "
        template.append(.list(entries.map(\.key), open: "{", separator: ", ", close: "}"))
        template.append(" |-> ")
        if entries.isEmpty {
            template.append("TRUE")
        } else if constantValue {
            template.append(entries[0].value)
        } else {
            template.append("CASE ")
            for (index, entry) in entries.enumerated() {
                template.append(index == 0 ? "(\(name) = " : " [] (\(name) = ")
                template.append(entry.key)
                template.append(") -> ")
                template.append(entry.value)
            }
        }
        template.append("]")
        return try .assembled(template)
    }

    package static func integerSyntax(_ value: Int) -> ExprSyntax {
        // TLC parses only 32-bit natural literals; split larger values into small operands.
        let radix = 1_000_000_000
        if (-radix...radix).contains(value) { return .integer(value) }
        let quotient = integerSyntax(value / radix)
        let remainder = value % radix
        // Multiplication binds before unary minus in the spelling "-q * radix".
        let sign = remainder < 0 ? "-" : "+"
        return ExprSyntax.parsed("(\(quotient) * \(radix) \(sign) \(remainder.magnitude))")!
    }

    package static func stringSyntax(_ value: String) -> ExprSyntax {
        ExprSyntax(StringLiteralExprSyntax(content: FormalStringEncoding.encode(value)))
    }
}
