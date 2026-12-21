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
    /// Observations made only while evaluating comparison fixtures with assumptions and no machine.
    case recordObservation, recordReturning
    /// The unbounded mathematical domain in an initializer written for proof.
    case integerDomain
    case intAdd, intSubtract, intMultiply, intDivide, intRemainder, intNegate
    /// The free functions `min(a, b)`, `max(a, b)` and `abs(x)` on `Int`.
    case intMinimum, intMaximum, intAbsolute
    case intLess, intLessOrEqual, intGreater, intGreaterOrEqual
    case equal, notEqual
    case and, or, not
    case closedRange, halfOpenRange, lowerBound, upperBound
    /// Materialize a range as a set or as an ascending array.
    case rangeMembers, rangeArray
    case setFlatten, arrayFlatten
    case powerSet, setContains, setUnion, setIntersection, setSubtracting, setCount, setIsEmpty, setIsSubset
    /// `s.symmetricDifference(t)`; `s.min()!` and `s.max()!` on a set of `Int`, which trap on an
    /// empty set.
    case setSymmetricDifference, setMinimum, setMaximum
    case arrayCount, arraySubscript, arrayAppending, arraySetting, arrayRepeating
    /// `Array(a.dropLast())`, empty for an empty array; what `a.removeLast()` leaves, which traps
    /// on an empty array; `Array(a.prefix(n))` and `Array(a.suffix(n))`, which trap on a negative
    /// `n` and take the whole array when `n` is past its length; `Array(a.reversed())`.
    case arrayDroppingLast, arrayRemovingLast, arrayPrefix, arraySuffix, arrayReversed
    /// `a.prefix(length: n)` uses the formal length. A negative length gives an empty
    /// sequence and a length past the end traps.
    case arrayFormalPrefix
    /// `a.sorted()` on an array of `Int`, and `s.sorted()` on a set of `Int`: least first.
    case arraySorted, setSorted
    /// What `a.remove(at: i)` leaves, which traps unless `i` is an index of `a`; the array after
    /// `a.insert(x, at: i)`, which traps unless `i` is an index of `a` or its length.
    case arrayRemovingAt, arrayInserting
    /// `a + b` on arrays; `Array(a.dropFirst())`, which is empty for an empty array; and what
    /// `a.removeFirst()` leaves, which traps on an empty array.
    case arrayConcat, arrayDroppingFirst, arrayRemovingFirst
    /// `Set(array)`: the elements without their order.
    case arrayElements
    /// `d[k]!`, which traps without the key; `d[k]`, which is `nil` without it; `d[k, default: v]`;
    /// the dictionary after `d[k] = v`; `d.keys`, `d.count`, `d.isEmpty`.
    case dictValue, dictLookup, dictValueOrDefault, dictSetting, dictKeys, dictCount, dictIsEmpty
    /// The dictionary after `d[k] = nil` or `d.removeValue(forKey: k)`: unchanged without the key.
    case dictRemoving
    /// `d.values`, where only which values are there matters and not how often: `Set(d.values)`,
    /// `d.values.contains(v)`, `d.values.allSatisfy { }`, `d.values.contains { }`.
    case dictValues
    /// `Dictionary.all(from: keys, to: values)`: every dictionary with exactly those keys and
    /// each value among those values.
    case dictAll, totalMapAll
    /// All sequences over a set, for membership tests.
    case sequences
    /// All arrays of the supplied lengths, optionally in nondecreasing order.
    case zeroBasedWords
    case arrays, sortedArrays
    /// A finite sum over map keys, and right folds over integer arrays.
    case mapSum, foldSum, foldProduct
    /// Make a `TotalMap` from entries. An update replaces a value and traps if the key is absent.
    case fixedDomain, replacingValue
    /// `x` used where `T?` is wanted, `x == nil`, and `x!`, which traps on `nil`.
    case optionalSome, optionalIsNil, optionalUnwrap

    /// The result type for these operand types, or `nil` if the operation does not take them.
    ///
    /// This is the only statement of each operation's typing. `Expr.apply` consults it, so an
    /// ill-typed application cannot be built.
    public func resultType(for operands: [ModelType]) -> ModelType? {
        switch self {
        case .integerDomain: operands.isEmpty ? .set(.int) : nil
        case .recordObservation: operands.count == 1 ? .bool : nil
        case .recordReturning: operands.count == 2 ? operands[1] : nil
        case .intAdd, .intSubtract, .intMultiply, .intDivide, .intRemainder, .intMinimum, .intMaximum:
            operands == [.int, .int] ? .int : nil
        case .intNegate, .intAbsolute:
            operands == [.int] ? .int : nil
        case .intLess, .intLessOrEqual, .intGreater, .intGreaterOrEqual:
            operands == [.int, .int] ? .bool : nil
        case .equal, .notEqual:
            operands.count == 2 && operands[0] == operands[1] ? .bool : nil
        case .and, .or:
            operands == [.bool, .bool] ? .bool : nil
        case .not:
            operands == [.bool] ? .bool : nil
        case .closedRange:
            operands == [.int, .int] ? .range(.closed) : nil
        case .halfOpenRange:
            operands == [.int, .int] ? .range(.halfOpen) : nil
        case .lowerBound, .upperBound:
            if operands.count == 1, case .range = operands[0] { .int } else { nil }
        case .rangeMembers:
            if operands.count == 1, case .range = operands[0] { .set(.int) } else { nil }
        case .rangeArray:
            if operands.count == 1, case .range = operands[0] { .array(.int) } else { nil }
        case .arrayFlatten:
            if operands.count == 1, case .array(.array(let element)) = operands[0] { .array(element) } else { nil }
        case .setFlatten:
            if operands.count == 1, case .set(.set(let element)) = operands[0] { .set(element) } else { nil }
        case .setIsSubset:
            if operands.count == 2, case .set = operands[0], operands[0] == operands[1] { .bool } else { nil }
        case .arrayConcat:
            if operands.count == 2, case .array = operands[0], operands[0] == operands[1] { operands[0] } else { nil }
        case .arraySorted:
            operands == [.array(.int)] ? .array(.int) : nil
        case .setSorted:
            operands == [.set(.int)] ? .array(.int) : nil
        case .dictValues:
            if operands.count == 1, let map = operands[0].mapTypes { .set(map.value) } else { nil }
        case .setMinimum, .setMaximum:
            operands == [.set(.int)] ? .int : nil
        case .arrayPrefix, .arrayFormalPrefix, .arraySuffix, .arrayRemovingAt:
            if operands.count == 2, case .array = operands[0], operands[1] == .int { operands[0] } else { nil }
        case .arrayInserting:
            if operands.count == 3, case .array(let element) = operands[0], element == operands[1], operands[2] == .int {
                operands[0]
            } else {
                nil
            }
        case .dictRemoving:
            if operands.count == 2, case .dictionary(let key, _) = operands[0], key == operands[1] { operands[0] } else { nil }
        case .arrayDroppingFirst, .arrayRemovingFirst, .arrayDroppingLast, .arrayRemovingLast, .arrayReversed:
            if operands.count == 1, case .array = operands[0] { operands[0] } else { nil }
        case .powerSet:
            if operands.count == 1, case .set = operands[0] { .set(operands[0]) } else { nil }
        case .setContains:
            if operands.count == 2, case .set(let element) = operands[0], element == operands[1] { .bool } else { nil }
        case .setUnion, .setIntersection, .setSubtracting, .setSymmetricDifference:
            if operands.count == 2, case .set = operands[0], operands[0] == operands[1] { operands[0] } else { nil }
        case .setCount:
            if operands.count == 1, case .set = operands[0] { .int } else { nil }
        case .setIsEmpty:
            if operands.count == 1, case .set = operands[0] { .bool } else { nil }
        case .arrayCount:
            if operands.count == 1, case .array = operands[0] { .int } else { nil }
        case .arrayRepeating:
            operands.count == 2 && operands[1] == .int ? .array(operands[0]) : nil
        case .arraySetting:
            if operands.count == 3, case .array(let element) = operands[0], operands[1] == .int, operands[2] == element {
                operands[0]
            } else { nil }
        case .arraySubscript:
            if operands.count == 2, case .array(let element) = operands[0], operands[1] == .int { element } else { nil }
        case .arrayAppending:
            if operands.count == 2, case .array(let element) = operands[0], element == operands[1] { operands[0] } else { nil }
        case .arrayElements:
            if operands.count == 1, case .array(let element) = operands[0] { .set(element) } else { nil }
        case .dictValue:
            if operands.count == 2, let map = operands[0].mapTypes, map.key == operands[1] { map.value } else { nil }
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
            if operands.count == 1, let map = operands[0].mapTypes { .set(map.key) } else { nil }
        case .dictCount:
            operands.count == 1 && operands[0].mapTypes != nil ? .int : nil
        case .dictIsEmpty:
            if operands.count == 1, case .dictionary = operands[0] { .bool } else { nil }
        case .dictAll, .totalMapAll:
            if operands.count == 2, case .set(let key) = operands[0], case .set(let value) = operands[1] {
                .set(self == .totalMapAll ? .totalMap(key, value) : .dictionary(key, value))
            } else { nil }
        case .mapSum:
            if operands.count == 2, let map = operands[0].mapTypes, map.value == .int, operands[1] == .set(map.key) { .int } else { nil }
        case .foldSum, .foldProduct:
            operands == [.array(.int), .int] ? .int : nil
        case .sequences:
            if operands.count == 1, case .set(let element) = operands[0] { .set(.array(element)) } else { nil }
        case .zeroBasedWords:
            if operands.count == 2, case .set(let element) = operands[0], operands[1] == .int {
                .set(.dictionary(.int, element))
            } else { nil }
        case .arrays, .sortedArrays:
            if operands.count == 2, case .set(let element) = operands[0], operands[1] == .set(.int),
                self == .arrays || element == .int {
                .set(.array(element))
            } else { nil }
        case .fixedDomain:
            if operands.count == 1, case .dictionary(let key, let value) = operands[0] { .totalMap(key, value) } else { nil }
        case .replacingValue:
            if operands.count == 3, case .totalMap(let key, let value) = operands[0], key == operands[1], value == operands[2] {
                operands[0]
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
