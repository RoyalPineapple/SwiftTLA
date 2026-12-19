import SwiftTLACheckedModel

/// How one operation of the subset is written in TLA+.
struct Rule {
    /// Builds the TLA+ from the translated operands.
    let tla: @Sendable ([TLA]) -> TLA
    /// The standard module the result needs, if any.
    var module: StandardModule?
    /// The condition on the translated operands under which Swift does not trap, for an
    /// operation that can. `Definedness` turns it into an invariant.
    var definedWhen: (@Sendable ([TLA]) -> TLA)?
    /// Whether the TLA+ form calls the `Swift…` definitions of `Prelude`.
    var usesPrelude = false
    /// Whether the TLA+ form names `None`.
    var usesNone = false
}

enum StandardModule: String, CaseIterable, Comparable {
    case integers = "Integers", finiteSets = "FiniteSets", sequences = "Sequences", tlc = "TLC"

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension Op {
    /// The table: one row for every operation the gate can accept. The `switch` has no
    /// `default`, so a new `Op` does not compile until it has a row here.
    var rule: Rule {
        switch self {
        // Overflow: TLC stops with an error past 32 bits, so a finished run proves no value left
        // that range, which is inside Swift's Int.
        case .intAdd: Rule(tla: { .infix(.plus, $0[0], $0[1]) }, module: .integers)
        case .intSubtract: Rule(tla: { .infix(.minus, $0[0], $0[1]) }, module: .integers)
        case .intMultiply: Rule(tla: { .infix(.times, $0[0], $0[1]) }, module: .integers)
        case .intNegate: Rule(tla: { .prefix(.negate, $0[0]) }, module: .integers)
        // Swift rounds a quotient toward zero and TLA+ rounds it down, so these go through the
        // prelude. Swift traps on a zero divisor.
        case .intDivide:
            Rule(
                tla: { .call(Prelude.quotient, [$0[0], $0[1]]) }, module: .integers,
                definedWhen: { .infix(.notEqual, $0[1], .int(0)) }, usesPrelude: true)
        case .intRemainder:
            Rule(
                tla: { .call(Prelude.remainder, [$0[0], $0[1]]) }, module: .integers,
                definedWhen: { .infix(.notEqual, $0[1], .int(0)) }, usesPrelude: true)
        case .intLess: Rule(tla: { .infix(.less, $0[0], $0[1]) }, module: .integers)
        case .intLessOrEqual: Rule(tla: { .infix(.lessOrEqual, $0[0], $0[1]) }, module: .integers)
        case .intGreater: Rule(tla: { .infix(.greater, $0[0], $0[1]) }, module: .integers)
        case .intGreaterOrEqual: Rule(tla: { .infix(.greaterOrEqual, $0[0], $0[1]) }, module: .integers)
        case .equal: Rule(tla: { .infix(.equal, $0[0], $0[1]) })
        case .notEqual: Rule(tla: { .infix(.notEqual, $0[0], $0[1]) })
        // `&&` and `||` skip their right side in Swift. That only shows when the right side can
        // trap; `Translator` asks for the right side's condition only where Swift evaluates it.
        case .and: Rule(tla: { .infix(.and, $0[0], $0[1]) })
        case .or: Rule(tla: { .infix(.or, $0[0], $0[1]) })
        case .not: Rule(tla: { .prefix(.not, $0[0]) })
        // Swift traps when a range's lower bound is above its upper bound; TLA+ gives the empty set.
        case .closedRange:
            Rule(tla: { .infix(.range, $0[0], $0[1]) }, module: .integers, definedWhen: { .infix(.lessOrEqual, $0[0], $0[1]) })
        case .halfOpenRange:
            Rule(
                tla: { .infix(.range, $0[0], .infix(.minus, $0[1], .int(1))) }, module: .integers,
                definedWhen: { .infix(.lessOrEqual, $0[0], $0[1]) })
        case .setIsSubset: Rule(tla: { .infix(.subsetOrEqual, $0[0], $0[1]) })
        case .arrayConcat: Rule(tla: { .infix(.concatenation, $0[0], $0[1]) }, module: .sequences)
        // `SubSeq` from 2 is the empty sequence when there is nothing after the first element.
        case .arrayDroppingFirst:
            Rule(tla: { .call(TLAName("SubSeq")!, [$0[0], .int(2), .call(TLAName("Len")!, [$0[0]])]) }, module: .sequences)
        case .arrayRemovingFirst:
            Rule(tla: { .call(TLAName("Tail")!, [$0[0]]) }, module: .sequences, definedWhen: { .infix(.notEqual, $0[0], .tuple([])) })
        case .setContains: Rule(tla: { .infix(.isIn, $0[1], $0[0]) })
        case .setUnion: Rule(tla: { .infix(.union, $0[0], $0[1]) })
        case .setIntersection: Rule(tla: { .infix(.intersection, $0[0], $0[1]) })
        case .setSubtracting: Rule(tla: { .infix(.setDifference, $0[0], $0[1]) })
        case .setCount: Rule(tla: { .call(TLAName("Cardinality")!, [$0[0]]) }, module: .finiteSets)
        case .setIsEmpty: Rule(tla: { .infix(.equal, $0[0], .set([])) })
        case .arrayCount: Rule(tla: { .call(TLAName("Len")!, [$0[0]]) }, module: .sequences)
        // A Swift array counts from 0 and a TLA+ sequence from 1. Swift traps outside the array.
        case .arraySubscript:
            Rule(
                tla: { .apply($0[0], [.infix(.plus, $0[1], .int(1))]) }, module: .sequences,
                definedWhen: {
                    .infix(.isIn, $0[1], .infix(.range, .int(0), .infix(.minus, .call(TLAName("Len")!, [$0[0]]), .int(1))))
                })
        // The elements of a sequence, as a set. `Translator` writes this one itself: it binds a name.
        case .arrayElements: Rule(tla: { $0[0] })
        // A dictionary is a function whose domain is its keys. Swift traps on `d[k]!` without
        // the key; a TLA+ function applied outside its domain has no meaning at all.
        case .dictValue:
            Rule(tla: { .apply($0[0], [$0[1]]) }, definedWhen: { .infix(.isIn, $0[1], .prefix(.domain, $0[0])) })
        case .dictLookup:
            Rule(
                tla: { .ifThenElse(.infix(.isIn, $0[1], .prefix(.domain, $0[0])), .apply($0[0], [$0[1]]), .name(Prelude.none)) },
                usesNone: true)
        case .dictValueOrDefault:
            Rule(tla: { .ifThenElse(.infix(.isIn, $0[1], .prefix(.domain, $0[0])), .apply($0[0], [$0[1]]), $0[2]) })
        // `@@` keeps the left side where both have the key, so this replaces or adds.
        case .dictSetting: Rule(tla: { .infix(.functionMerge, .infix(.functionPair, $0[1], $0[2]), $0[0]) }, module: .tlc)
        case .dictKeys: Rule(tla: { .prefix(.domain, $0[0]) })
        case .dictCount: Rule(tla: { .call(TLAName("Cardinality")!, [.prefix(.domain, $0[0])]) }, module: .finiteSets)
        case .dictIsEmpty: Rule(tla: { .infix(.equal, .prefix(.domain, $0[0]), .set([])) })
        case .dictAll: Rule(tla: { .functionSet($0[0], $0[1]) })
        // An optional that holds a value is written as the value; `nil` is `None`.
        case .optionalSome: Rule(tla: { $0[0] })
        case .optionalIsNil: Rule(tla: { .infix(.equal, $0[0], .name(Prelude.none)) }, usesNone: true)
        case .optionalUnwrap:
            Rule(tla: { $0[0] }, definedWhen: { .infix(.notEqual, $0[0], .name(Prelude.none)) }, usesNone: true)
        case .arrayAppending: Rule(tla: { .call(TLAName("Append")!, [$0[0], $0[1]]) }, module: .sequences)
        }
    }
}
