import SwiftTLACheckedModel

/// The accepted subset, as tables. A Swift operator or member that is not a row here is refused.
enum Subset {
    /// `a op b`, tried in order; the first row whose operation takes the operand types wins.
    static let infix: [String: [Op]] = [
        "+": [.intAdd, .arrayConcat], "-": [.intSubtract], "*": [.intMultiply], "/": [.intDivide], "%": [.intRemainder],
        "<": [.intLess], "<=": [.intLessOrEqual], ">": [.intGreater], ">=": [.intGreaterOrEqual],
        "==": [.equal], "!=": [.notEqual], "&&": [.and], "||": [.or], "...": [.closedRange], "..<": [.halfOpenRange]
    ]

    static let prefix: [String: Op] = ["!": .not, "-": .intNegate]

    /// `x += e` and friends: the operation applied to the old value.
    static let compound: [String: Op] = ["+=": .intAdd, "-=": .intSubtract, "*=": .intMultiply, "/=": .intDivide, "%=": .intRemainder]

    /// `base.name`, by the kind of `base`.
    static func property(_ name: String, on type: ModelType) -> Op? {
        switch (type, name) {
        case (.set, "count"): .setCount
        case (.set, "isEmpty"): .setIsEmpty
        case (.array, "count"): .arrayCount
        case (.dictionary, "keys"), (.totalMap, "keys"): .dictKeys
        case (.dictionary, "count"), (.totalMap, "count"): .dictCount
        case (.dictionary, "isEmpty"): .dictIsEmpty
        default: nil
        }
    }

    /// `base.name(argument)`, by the kind of `base`.
    static func method(_ name: String, on type: ModelType) -> Op? {
        switch (type, name) {
        case (.set, "contains"): .setContains
        case (.set, "union"): .setUnion
        case (.set, "intersection"): .setIntersection
        case (.set, "subtracting"): .setSubtracting
        case (.set, "isSubset"): .setIsSubset
        case (.set, "symmetricDifference"): .setSymmetricDifference
        default: nil
        }
    }

    /// `name(a, b)` and `name(x)` that Swift itself declares, on `Int`.
    static let free: [String: Op] = ["min": .intMinimum, "max": .intMaximum, "abs": .intAbsolute]

    /// `Array(base.name())` and `Array(base.name(count))` on an array. Alone, each of these is a
    /// view into the array and not an array, so it is accepted only inside `Array(...)`.
    static let views: [String: (op: Op, takesCount: Bool)] = [
        "dropFirst": (.arrayDroppingFirst, false), "dropLast": (.arrayDroppingLast, false), "reversed": (.arrayReversed, false),
        "prefix": (.arrayPrefix, true), "suffix": (.arraySuffix, true)
    ]

    /// `base.name()` on a set or an array of `Int`: `nil` when there is nothing in it.
    static let extremes: [String: Op] = ["min": .setMinimum, "max": .setMaximum]

    /// `base.name()`, by the kind of `base`.
    static func nullary(_ name: String, on type: ModelType) -> Op? {
        switch (type, name) {
        case (.array(.int), "sorted"): .arraySorted
        case (.set(.int), "sorted"): .setSorted
        default: nil
        }
    }

    /// `base.name { element in condition }`.
    static let closures: [String: Expr.Quantifier] = ["allSatisfy": .allSatisfy, "contains": .containsWhere, "filter": .filter]

    /// `place.name(argument)` as a statement: the operation that gives the place its new value.
    static func mutation(_ name: String, on type: ModelType) -> Op? {
        switch (type, name) {
        case (.set, "formUnion"): .setUnion
        case (.set, "subtract"): .setSubtracting
        case (.set, "formIntersection"): .setIntersection
        case (.array, "append"): .arrayAppending
        default: nil
        }
    }
}
