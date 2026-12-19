import SwiftTLACheckedModel

/// How one operation of the subset is written in TLA+.
struct Rule {
    /// Builds the TLA+ from the translated operands.
    let tla: @Sendable ([TLA]) -> TLA
    /// The standard module the result needs, if any.
    var module: StandardModule?
}

enum StandardModule: String, CaseIterable, Comparable {
    case integers = "Integers", finiteSets = "FiniteSets", sequences = "Sequences"

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension Op {
    /// The table: one row for every operation the gate can accept. The `switch` has no
    /// `default`, so a new `Op` does not compile until it has a row here.
    ///
    /// `nil` marks an operation that can trap in Swift for a reason TLC would not report
    /// (a zero divisor, an index out of range). Those need the definedness pass, which is not
    /// built yet; until it is, the export stops on them and does not write TLA+ that could
    /// silently disagree with the Swift.
    var rule: Rule? {
        switch self {
        // Overflow: TLC stops with an error past 32 bits, so a finished run proves no value left
        // that range, which is inside Swift's Int.
        case .intAdd: Rule(tla: { .infix(.plus, $0[0], $0[1]) }, module: .integers)
        case .intSubtract: Rule(tla: { .infix(.minus, $0[0], $0[1]) }, module: .integers)
        case .intMultiply: Rule(tla: { .infix(.times, $0[0], $0[1]) }, module: .integers)
        case .intNegate: Rule(tla: { .prefix(.negate, $0[0]) }, module: .integers)
        case .intDivide, .intRemainder: nil
        case .intLess: Rule(tla: { .infix(.less, $0[0], $0[1]) }, module: .integers)
        case .intLessOrEqual: Rule(tla: { .infix(.lessOrEqual, $0[0], $0[1]) }, module: .integers)
        case .intGreater: Rule(tla: { .infix(.greater, $0[0], $0[1]) }, module: .integers)
        case .intGreaterOrEqual: Rule(tla: { .infix(.greaterOrEqual, $0[0], $0[1]) }, module: .integers)
        case .equal: Rule(tla: { .infix(.equal, $0[0], $0[1]) })
        case .notEqual: Rule(tla: { .infix(.notEqual, $0[0], $0[1]) })
        // `&&` and `||` skip their right side in Swift. That only shows when the right side can
        // trap, and no operation with a rule here can.
        case .and: Rule(tla: { .infix(.and, $0[0], $0[1]) })
        case .or: Rule(tla: { .infix(.or, $0[0], $0[1]) })
        case .not: Rule(tla: { .prefix(.not, $0[0]) })
        case .closedRange: Rule(tla: { .infix(.range, $0[0], $0[1]) }, module: .integers)
        case .setContains: Rule(tla: { .infix(.isIn, $0[1], $0[0]) })
        case .setUnion: Rule(tla: { .infix(.union, $0[0], $0[1]) })
        case .setIntersection: Rule(tla: { .infix(.intersection, $0[0], $0[1]) })
        case .setSubtracting: Rule(tla: { .infix(.setDifference, $0[0], $0[1]) })
        case .setCount: Rule(tla: { .call(TLAName("Cardinality")!, [$0[0]]) }, module: .finiteSets)
        case .setIsEmpty: Rule(tla: { .infix(.equal, $0[0], .set([])) })
        case .arrayCount: Rule(tla: { .call(TLAName("Len")!, [$0[0]]) }, module: .sequences)
        case .arraySubscript: nil
        case .arrayAppending: Rule(tla: { .call(TLAName("Append")!, [$0[0], $0[1]]) }, module: .sequences)
        }
    }
}
