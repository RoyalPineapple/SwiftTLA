import SwiftTLA
import SwiftTLACheckedModel

private typealias DomainExpression = SwiftTLACheckedModel.Expr

extension Model {
    /// Enumerate the same formal arguments an exported action can take. A state
    /// expression is not an input population and must not silently become empty.
    func actionValues(_ parameter: Parameter, settings supplied: TLAStateProjection?) throws -> [TLAValue] {
        let failure = EvidenceFormatError.invalidField(record: parameter.name.swift, field: "finite action domain")
        func resolved(_ expression: DomainExpression) -> DomainExpression {
            switch expression.kind {
            case .constant(let id): return resolved(constants[id.index].value)
            case .setting(let id): return settings[id.index].value ?? expression
            default: return expression
            }
        }
        func literal(_ expression: DomainExpression) throws -> TLAValue {
            let item = resolved(expression)
            switch item.kind {
            case .int(let n): return .int(n)
            case .bool(let b): return .bool(b)
            case .string(let s): return .string(s)
            case .enumCase(let index, let payload):
                guard case .enumeration(let family) = item.type, !family.tagged, !family.isUnion, payload.isEmpty else { throw failure }
                return family.cases[index].formalValue
            case .record(let fields):
                guard case .record(let record) = item.type else { throw failure }
                return .record(TLARecord(try zip(record.fields, fields).map { .init($0.name, try literal($1)) }))
            default: throw failure
            }
        }
        func population(_ source: DomainExpression) throws -> [TLAValue] {
            if case .setting(let id) = source.kind, let key = TLAStateProjection.Token(validating: settings[id.index].name.swift),
               let domain = supplied?.value(for: key) {
                switch domain {
                case .set(let values): return values.sorted()
                case .tuple(let values): return Set(values).sorted()
                default: throw failure
                }
            }
            switch resolved(source).kind {
            case .arrayLiteral(let items), .setLiteral(let items): return try Set(items.map(literal)).sorted()
            case .allCases:
                guard case .enumeration(let family) = parameter.type, !family.tagged, !family.isUnion else { throw failure }
                return family.cases.map(\.formalValue).sorted()
            case .apply(.arrayElements, let parts): return try population(parts[0])
            case .apply(.rangeMembers, let parts):
                guard case .apply(let op, let limits) = resolved(parts[0]).kind, op == .closedRange || op == .halfOpenRange,
                      case .int(let lower) = resolved(limits[0]).kind, case .int(let upper) = resolved(limits[1]).kind,
                      lower <= upper, lower >= Int32.min, upper <= Int32.max else { throw failure }
                return (lower..<(op == .closedRange ? upper + 1 : upper)).map(TLAValue.int)
            default: throw failure
            }
        }
        switch (parameter.domain, parameter.type) {
        case (.wholeType, .bool): return [.bool(false), .bool(true)]
        case (.wholeType, .enumeration(let family)) where !family.tagged && !family.isUnion: return family.cases.map(\.formalValue)
        case (.members(let source), _): return try population(source)
        default: throw failure
        }
    }
}
