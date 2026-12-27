import SwiftTLA
import SwiftTLACheckedModel

extension CheckedModel {
    /// Conditional properties need a separate start for each configured input.
    /// Use the same domains as action labels, including mapped record sets.
    func temporalBindings() throws -> [Int: [[Literal]]] {
        var result: [Int: [[Literal]]] = [:]
        for (index, temporal) in temporals.enumerated() {
            guard case .conditional = temporal.shape, !temporal.parameters.isEmpty else { continue }
            var calls: [[TLAValue]] = [[]]
            for parameter in temporal.parameters {
                calls = try calls.flatMap { arguments in
                    try actionValues(parameter, after: arguments).map { arguments + [$0] }
                }
            }
            result[index] = try calls.map { arguments in
                try zip(arguments, temporal.parameters).map { try $0.literal(of: $1.type, at: $1.span) }
            }
        }
        return result
    }

    /// Enumerate action labels from the checked input domains. The native
    /// machine's enabled actions are independent evidence and may be fewer.
    func actionValues(_ parameter: Parameter, after arguments: [TLAValue]) throws -> [TLAValue] {
        let domain = ActionDomain(model: self, name: parameter.name.swift, parameters: arguments)
        switch (parameter.domain, parameter.type) {
        case (.wholeType, .bool): return [.bool(false), .bool(true)]
        case (.wholeType, .enumeration(let family)) where !family.tagged && !family.isUnion: return family.cases.map(\.formalValue)
        case (.members(let source), _): return try Set(domain.members(domain.value(source))).sorted()
        default: throw domain.failure
        }
    }
}

/// Only configuration expressions are inputs. A state-dependent expression cannot
/// supply a fixed list of calls for the trace reader.
private struct ActionDomain {
    let model: CheckedModel
    let name: String
    var parameters: [TLAValue]
    var locals: [Int: TLAValue] = [:]
    /// How many helper calls enclose this expression. The gate accepts only recursion that ends; the limit keeps a
    /// long one from exhausting the stack.
    var depth = 0
    private static let deepestCall = 200

    var failure: EvidenceFormatError { .invalidField(record: name, field: "finite action domain") }

    func members(_ input: TLAValue) throws -> [TLAValue] {
        switch input {
        case .set(let values): return values.sorted()
        case .tuple(let values): return values
        default: throw failure
        }
    }

    func value(_ expression: Literal) throws -> TLAValue {
        switch expression.kind {
        case .int(let n): return .int(n)
        case .bool(let b): return .bool(b)
        case .string(let s): return .string(s)
        case .keyValue(let key): return key.formalValue
        case .enumCase(let index, let payload):
            guard case .enumeration(let family) = expression.type, !family.tagged, !family.isUnion, payload.isEmpty else { throw failure }
            return family.cases[index].formalValue
        case .record(let fields):
            guard case .record(let record) = expression.type else { throw failure }
            if record.isTuple { return .tuple(try fields.map(value)) }
            return .record(TLARecord(try zip(record.fields, fields).map { .init(Name.unescaped($0.name), try value($1)) }))
        case .recordField(let base, let index):
            guard case .record(let type) = base.type else { throw failure }
            switch try value(base) {
            case .record(let record):
                guard let field = record.value(named: Name.unescaped(type.fields[index].name)) else { throw failure }
                return field
            case .tuple(let values) where type.isTuple: return values[index]
            default: throw failure
            }
        case .constant(let id): return try value(model.constants[id.index].value)
        case .setting(let id):
            guard let supplied = model.settings[id.index].value else { throw failure }
            return try value(supplied)
        case .parameter(let id):
            guard parameters.indices.contains(id.index) else { throw failure }
            return parameters[id.index]
        case .local(let id):
            guard let bound = locals[id.index] else { throw failure }
            return bound
        case .call(let id, let arguments):
            var inner = self
            inner.depth += 1
            guard inner.depth <= Self.deepestCall else { throw failure }
            inner.parameters = try arguments.map(value)
            return try inner.value(model.helpers[id.index].value)
        case .allCases:
            guard case .array(.enumeration(let family)) = expression.type, !family.tagged && !family.isUnion else { throw failure }
            return .tuple(family.cases.map(\.formalValue))
        case .arrayLiteral(let items): return .tuple(try items.map(value))
        case .setLiteral(let items): return .set(try Set(items.map(value)))
        case .mapped(let variable, let over, let body):
            var inner = self
            let mapped = try members(value(over)).map { member in
                inner.locals[variable.index] = member
                return try inner.value(body)
            }
            if case .set = expression.type { return .set(Set(mapped)) }
            return .tuple(mapped)
        case .conditional(let test, let yes, let no): return try value(try holds(test) ? yes : no)
        case .apply(.and, let parts): return .bool(try holds(parts[0]) && holds(parts[1]))
        case .apply(.or, let parts): return .bool(try holds(parts[0]) || holds(parts[1]))
        case .apply(let operation, let parts): return try apply(operation, parts.map(value))
        default: throw failure
        }
    }

    private func holds(_ condition: Literal) throws -> Bool {
        guard case .bool(let holds) = try value(condition) else { throw failure }
        return holds
    }

    private func integers(_ values: [TLAValue]) throws -> (Int, Int) {
        guard values.count == 2, case .int(let left) = values[0], case .int(let right) = values[1] else { throw failure }
        return (left, right)
    }

    private func apply(_ operation: Op, _ values: [TLAValue]) throws -> TLAValue {
        switch operation {
        case .closedRange, .halfOpenRange:
            guard case .int(let lower) = values[0], case .int(let upper) = values[1],
                  lower <= upper, lower >= Int32.min, upper <= Int32.max else { throw failure }
            return .tuple((lower..<(operation == .closedRange ? upper + 1 : upper)).map(TLAValue.int))
        case .rangeMembers, .arrayElements: return .set(try Set(members(values[0])))
        case .rangeArray: return values[0]
        case .arrayCount:
            guard case .tuple(let elements) = values[0] else { throw failure }
            return .int(elements.count)
        case .intNegate:
            return try apply(.intSubtract, [.int(0)] + values)
        case .intAdd, .intSubtract, .intMultiply, .intDivide, .intRemainder:
            let (left, right) = try integers(values)
            let (result, overflow) = switch operation {
            case .intAdd: left.addingReportingOverflow(right)
            case .intSubtract: left.subtractingReportingOverflow(right)
            case .intMultiply: left.multipliedReportingOverflow(by: right)
            case .intDivide: left.dividedReportingOverflow(by: right)
            default: left.remainderReportingOverflow(dividingBy: right)
            }
            guard !overflow else { throw failure }
            return .int(result)
        case .intLess, .intLessOrEqual, .intGreater, .intGreaterOrEqual:
            let (left, right) = try integers(values)
            return switch operation {
            case .intLess: .bool(left < right)
            case .intLessOrEqual: .bool(left <= right)
            case .intGreater: .bool(left > right)
            default: .bool(left >= right)
            }
        case .equal: return .bool(values[0] == values[1])
        case .notEqual: return .bool(values[0] != values[1])
        case .not:
            guard case .bool(let holds) = values[0] else { throw failure }
            return .bool(!holds)
        case .setUnion, .setSubtracting:
            guard case .set(let left) = values[0], case .set(let right) = values[1] else { throw failure }
            return .set(operation == .setUnion ? left.union(right) : left.subtracting(right))
        case .powerSet:
            guard case .set(let elements) = values[0] else { throw failure }
            return .set(try Set(_NativeMachineOperations.powerSet(elements).map(TLAValue.set)))
        case .setFlatten:
            return .set(try Set(members(values[0]).flatMap(members)))
        case .arrays:
            let elements = try members(values[0])
            var result: Set<TLAValue> = []
            for length in try members(values[1]) {
                guard case .int(let count) = length, count >= 0 else { throw failure }
                var sequences: [[TLAValue]] = [[]]
                for _ in 0..<count {
                    sequences = sequences.flatMap { prefix in elements.map { prefix + [$0] } }
                }
                result.formUnion(sequences.map(TLAValue.tuple))
            }
            return .set(result)
        default: throw failure
        }
    }
}
