/// One operation of the accepted Swift subset, with Swift's meaning.
///
/// This list is the subset. The gate's tables map Swift syntax to an `Op`; the export maps each
/// `Op` to TLA+ with a `switch` that has no `default`. So a Swift construct the gate accepts
/// without a TLA+ rule does not compile, and nothing outside this list can reach the export.
///
/// An `Op` is specific to its operand types (`intAdd`, not "add"), because the gate knows the
/// types when it picks the row. `intAdd` traps on overflow and `intDivide` truncates toward zero
/// and traps on a zero divisor, as in Swift. How that is written in TLA+ is the export's concern.
public enum Op: String, Hashable, Sendable, CaseIterable {
    case intAdd, intSubtract, intMultiply, intDivide, intRemainder, intNegate
    case intLess, intLessOrEqual, intGreater, intGreaterOrEqual
    case equal, notEqual
    case and, or, not
    case closedRange
    /// `a..<b`: like `a...b`, the set of its members.
    case halfOpenRange
    case setContains, setUnion, setIntersection, setSubtracting, setCount, setIsEmpty, setIsSubset
    case arrayCount, arraySubscript, arrayAppending
    /// `a + b` on arrays; `Array(a.dropFirst())`, which is empty for an empty array; and what
    /// `a.removeFirst()` leaves, which traps on an empty array.
    case arrayConcat, arrayDroppingFirst, arrayRemovingFirst
    /// `Set(array)`: the elements without their order.
    case arrayElements
    /// `d[k]!`, which traps without the key; `d[k]`, which is `nil` without it; `d[k, default: v]`;
    /// the dictionary after `d[k] = v`; `d.keys`, `d.count`, `d.isEmpty`.
    case dictValue, dictLookup, dictValueOrDefault, dictSetting, dictKeys, dictCount, dictIsEmpty
    /// `Dictionary.all(from: keys, to: values)`: every dictionary with exactly those keys and
    /// each value among those values.
    case dictAll
    /// `x` used where `T?` is wanted, `x == nil`, and `x!`, which traps on `nil`.
    case optionalSome, optionalIsNil, optionalUnwrap

    /// The result type for these operand types, or `nil` if the operation does not take them.
    ///
    /// This is the only statement of each operation's typing. `Expr.apply` consults it, so an
    /// ill-typed application cannot be built.
    public func resultType(for operands: [ModelType]) -> ModelType? {
        switch self {
        case .intAdd, .intSubtract, .intMultiply, .intDivide, .intRemainder:
            operands == [.int, .int] ? .int : nil
        case .intNegate:
            operands == [.int] ? .int : nil
        case .intLess, .intLessOrEqual, .intGreater, .intGreaterOrEqual:
            operands == [.int, .int] ? .bool : nil
        case .equal, .notEqual:
            operands.count == 2 && operands[0] == operands[1] ? .bool : nil
        case .and, .or:
            operands == [.bool, .bool] ? .bool : nil
        case .not:
            operands == [.bool] ? .bool : nil
        case .halfOpenRange:
            operands == [.int, .int] ? .set(.int) : nil
        case .setIsSubset:
            if operands.count == 2, case .set = operands[0], operands[0] == operands[1] { .bool } else { nil }
        case .arrayConcat:
            if operands.count == 2, case .array = operands[0], operands[0] == operands[1] { operands[0] } else { nil }
        case .arrayDroppingFirst, .arrayRemovingFirst:
            if operands.count == 1, case .array = operands[0] { operands[0] } else { nil }
        case .closedRange:
            // `1...3` is the set of its members. Nothing in the subset reads a range's order.
            operands == [.int, .int] ? .set(.int) : nil
        case .setContains:
            if operands.count == 2, case .set(let element) = operands[0], element == operands[1] { .bool } else { nil }
        case .setUnion, .setIntersection, .setSubtracting:
            if operands.count == 2, case .set = operands[0], operands[0] == operands[1] { operands[0] } else { nil }
        case .setCount:
            if operands.count == 1, case .set = operands[0] { .int } else { nil }
        case .setIsEmpty:
            if operands.count == 1, case .set = operands[0] { .bool } else { nil }
        case .arrayCount:
            if operands.count == 1, case .array = operands[0] { .int } else { nil }
        case .arraySubscript:
            if operands.count == 2, case .array(let element) = operands[0], operands[1] == .int { element } else { nil }
        case .arrayAppending:
            if operands.count == 2, case .array(let element) = operands[0], element == operands[1] { operands[0] } else { nil }
        case .arrayElements:
            if operands.count == 1, case .array(let element) = operands[0] { .set(element) } else { nil }
        case .dictValue:
            if operands.count == 2, case .dictionary(let key, let value) = operands[0], key == operands[1] { value } else { nil }
        case .dictLookup:
            if operands.count == 2, case .dictionary(let key, let value) = operands[0], key == operands[1], !value.isOptional {
                .optional(value)
            } else { nil }
        case .dictValueOrDefault:
            if operands.count == 3, case .dictionary(let key, let value) = operands[0], key == operands[1], value == operands[2] {
                value
            } else { nil }
        case .dictSetting:
            if operands.count == 3, case .dictionary(let key, let value) = operands[0], key == operands[1], value == operands[2] {
                operands[0]
            } else { nil }
        case .dictKeys:
            if operands.count == 1, case .dictionary(let key, _) = operands[0] { .set(key) } else { nil }
        case .dictCount:
            if operands.count == 1, case .dictionary = operands[0] { .int } else { nil }
        case .dictIsEmpty:
            if operands.count == 1, case .dictionary = operands[0] { .bool } else { nil }
        case .dictAll:
            if operands.count == 2, case .set(let key) = operands[0], case .set(let value) = operands[1] {
                .set(.dictionary(key, value))
            } else { nil }
        case .optionalSome:
            if operands.count == 1, !operands[0].isOptional { .optional(operands[0]) } else { nil }
        case .optionalIsNil:
            if operands.count == 1, operands[0].isOptional { .bool } else { nil }
        case .optionalUnwrap:
            if operands.count == 1, case .optional(let wrapped) = operands[0] { wrapped } else { nil }
        }
    }
}
