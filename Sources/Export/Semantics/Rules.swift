import SwiftTLACheckedModel

/// Only marked enum optionals use the literal string. Other optionals
/// need the model value chosen by Names.
struct NilEncoding: Sendable {
    let name: TLAName
    let isString: Bool
    var value: TLA { isString ? .string("none") : .name(name) }
}

/// How one operation of the subset is written in TLA+.
struct Rule {
    /// Builds the TLA+ from the translated operands.
    let tla: @Sendable ([TLA]) -> TLA
    /// The standard module the result needs, if any.
    var module: StandardModule?
    /// The condition on the translated operands under which Swift does not trap, for an
    /// operation that can. `Definedness` turns it into an invariant.
    var definedWhen: (@Sendable ([TLA]) -> TLA)?
    /// The definition of `Prelude` the TLA+ form calls, if any.
    var prelude: Prelude?
    /// Whether the TLA+ form names `None`.
    var usesNone = false
}

enum StandardModule: String, CaseIterable, Comparable {
    case integers = "Integers", finiteSets = "FiniteSets", sequences = "Sequences", tlc = "TLC"

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension Op {
    private static func len(_ sequence: TLA) -> TLA { .call(TLAName("Len")!, [sequence]) }
    private static func subSeq(_ sequence: TLA, _ from: TLA, _ to: TLA) -> TLA { .call(TLAName("SubSeq")!, [sequence, from, to]) }

    /// The table: one row for every operation the gate can accept. The `switch` has no
    /// `default`, so a new `Op` does not compile until it has a row here.
    var rule: Rule { rule(none: NilEncoding(name: Prelude.none, isString: false)) }

    func rule(none: NilEncoding) -> Rule {
        switch self {
        // Overflow: TLC stops with an error past 32 bits, so a finished run proves no value left
        // that range, which is inside Swift's Int.
        case .integerDomain: Rule(tla: { _ in .name(TLAName("Int")!) }, module: .integers)
        case .recordObservation: Rule(tla: { .call(TLAName("PrintT")!, $0) }, module: .tlc)
        case .recordReturning: Rule(tla: { .call(TLAName("Print")!, $0) }, module: .tlc)
        case .intAdd: Rule(tla: { .infix(.plus, $0[0], $0[1]) }, module: .integers)
        case .intSubtract: Rule(tla: { .infix(.minus, $0[0], $0[1]) }, module: .integers)
        case .intMultiply: Rule(tla: { .infix(.times, $0[0], $0[1]) }, module: .integers)
        case .intNegate: Rule(tla: { .prefix(.negate, $0[0]) }, module: .integers)
        // Swift rounds a quotient toward zero and TLA+ rounds it down, so these go through the
        // prelude. Swift traps on a zero divisor.
        case .intDivide:
            Rule(
                tla: { .call(Prelude.quotient.name, [$0[0], $0[1]]) }, module: .integers,
                definedWhen: { .infix(.notEqual, $0[1], .int(0)) }, prelude: .quotient)
        case .intRemainder:
            Rule(
                tla: { .call(Prelude.remainder.name, [$0[0], $0[1]]) }, module: .integers,
                definedWhen: { .infix(.notEqual, $0[1], .int(0)) }, prelude: .remainder)
        // An operand is written twice, which is the same value both times: nothing here has an effect.
        case .intMinimum: Rule(tla: { .ifThenElse(.infix(.lessOrEqual, $0[0], $0[1]), $0[0], $0[1]) }, module: .integers)
        case .intMaximum: Rule(tla: { .ifThenElse(.infix(.greaterOrEqual, $0[0], $0[1]), $0[0], $0[1]) }, module: .integers)
        // `abs(Int.min)` traps in Swift. TLC stops long before that number, as for all overflow.
        case .intAbsolute: Rule(tla: { .call(Prelude.absolute.name, [$0[0]]) }, module: .integers, prelude: .absolute)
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
        case .closedRange, .halfOpenRange:
            Rule(tla: { .record([(TLAName("lowerBound")!, $0[0]), (TLAName("upperBound")!, $0[1])]) },
                module: .integers, definedWhen: { .infix(.lessOrEqual, $0[0], $0[1]) })
        case .lowerBound: Rule(tla: { .field($0[0], TLAName("lowerBound")!) })
        case .upperBound: Rule(tla: { .field($0[0], TLAName("upperBound")!) })
        // The translator reads a range's type to choose its last element.
        case .rangeMembers, .rangeArray: Rule(tla: { $0[0] })
        case .setFlatten: Rule(tla: { .prefix(.bigUnion, $0[0]) })
        case .arrayFlatten: Rule(tla: { .call(Prelude.flatten.name, [$0[0]]) }, module: .sequences, prelude: .flatten)
        case .setIsSubset: Rule(tla: { .infix(.subsetOrEqual, $0[0], $0[1]) })
        case .arrayConcat: Rule(tla: { .infix(.concatenation, $0[0], $0[1]) }, module: .sequences)
        // `SubSeq` from 2 is the empty sequence when there is nothing after the first element.
        case .arrayDroppingFirst:
            Rule(tla: { .call(TLAName("SubSeq")!, [$0[0], .int(2), .call(TLAName("Len")!, [$0[0]])]) }, module: .sequences)
        case .arrayRemovingFirst:
            Rule(tla: { .call(TLAName("Tail")!, [$0[0]]) }, module: .sequences, definedWhen: { .infix(.notEqual, $0[0], .tuple([])) })
        // `SubSeq` to one before the end is the empty sequence when there is no element to drop.
        case .arrayDroppingLast: Rule(tla: { Self.subSeq($0[0], .int(1), .infix(.minus, Self.len($0[0]), .int(1))) }, module: .sequences)
        case .arrayRemovingLast:
            Rule(
                tla: { Self.subSeq($0[0], .int(1), .infix(.minus, Self.len($0[0]), .int(1))) }, module: .sequences,
                definedWhen: { .infix(.notEqual, $0[0], .tuple([])) })
        // Swift takes what there is when `n` is past the length, and traps on a negative `n`.
        case .arrayPrefix:
            Rule(
                tla: { Self.subSeq($0[0], .int(1), .ifThenElse(.infix(.lessOrEqual, $0[1], Self.len($0[0])), $0[1], Self.len($0[0]))) },
                module: .sequences, definedWhen: { .infix(.greaterOrEqual, $0[1], .int(0)) })
        case .arrayFormalPrefix:
            Rule(tla: { Self.subSeq($0[0], .int(1), .ifThenElse(.infix(.less, $0[1], .int(0)), .int(0), $0[1])) }, module: .sequences,
                definedWhen: { .infix(.lessOrEqual, $0[1], Self.len($0[0])) })
        case .arraySuffix:
            Rule(
                tla: {
                    let from = TLA.infix(.plus, .infix(.minus, Self.len($0[0]), $0[1]), .int(1))
                    return Self.subSeq($0[0], .ifThenElse(.infix(.lessOrEqual, $0[1], Self.len($0[0])), from, .int(1)), Self.len($0[0]))
                }, module: .sequences, definedWhen: { .infix(.greaterOrEqual, $0[1], .int(0)) })
        case .arrayReversed: Rule(tla: { .call(Prelude.reversed.name, [$0[0]]) }, module: .sequences, prelude: .reversed)
        case .arraySorted: Rule(tla: { .call(Prelude.sortedSequence.name, [$0[0]]) }, module: .tlc, prelude: .sortedSequence)
        case .setSorted: Rule(tla: { .call(Prelude.sorted.name, [$0[0]]) }, module: .finiteSets, prelude: .sorted)
        case .arrayRemovingAt:
            Rule(
                tla: {
                    .infix(.concatenation, Self.subSeq($0[0], .int(1), $0[1]), Self.subSeq($0[0], .infix(.plus, $0[1], .int(2)), Self.len($0[0])))
                }, module: .sequences,
                definedWhen: { .infix(.isIn, $0[1], .infix(.range, .int(0), .infix(.minus, Self.len($0[0]), .int(1)))) })
        case .arrayInserting:
            Rule(
                tla: {
                    let before = Self.subSeq($0[0], .int(1), $0[2])
                    let after = Self.subSeq($0[0], .infix(.plus, $0[2], .int(1)), Self.len($0[0]))
                    return .infix(.concatenation, .infix(.concatenation, before, .tuple([$0[1]])), after)
                }, module: .sequences, definedWhen: { .infix(.isIn, $0[2], .infix(.range, .int(0), Self.len($0[0]))) })
        case .powerSet: Rule(tla: { .prefix(.powerSet, $0[0]) })
        case .setContains: Rule(tla: { .infix(.isIn, $0[1], $0[0]) })
        case .setUnion: Rule(tla: { .infix(.union, $0[0], $0[1]) })
        case .setIntersection: Rule(tla: { .infix(.intersection, $0[0], $0[1]) })
        case .setSubtracting: Rule(tla: { .infix(.setDifference, $0[0], $0[1]) })
        case .setSymmetricDifference:
            Rule(tla: { .infix(.union, .infix(.setDifference, $0[0], $0[1]), .infix(.setDifference, $0[1], $0[0])) })
        // `min()` and `max()` are `nil` for an empty set, so `!` on them traps there.
        case .setMinimum:
            Rule(
                tla: { .call(Prelude.minimum.name, [$0[0]]) }, module: .integers, definedWhen: { .infix(.notEqual, $0[0], .set([])) },
                prelude: .minimum)
        case .setMaximum:
            Rule(
                tla: { .call(Prelude.maximum.name, [$0[0]]) }, module: .integers, definedWhen: { .infix(.notEqual, $0[0], .set([])) },
                prelude: .maximum)
        case .setCount: Rule(tla: { .call(TLAName("Cardinality")!, [$0[0]]) }, module: .finiteSets)
        case .setIsEmpty: Rule(tla: { .infix(.equal, $0[0], .set([])) })
        case .arrayCount: Rule(tla: { .call(TLAName("Len")!, [$0[0]]) }, module: .sequences)
        // A Swift array counts from 0 and a TLA+ sequence from 1. Swift traps outside the array.
        case .arrayRepeating:
            Rule(tla: { .call(Prelude.repeated.name, $0) }, module: .integers,
                definedWhen: { .infix(.greaterOrEqual, $0[1], .int(0)) }, prelude: .repeated)
        case .arraySetting:
            Rule(tla: { .except($0[0], index: .infix(.plus, $0[1], .int(1)), $0[2]) }, module: .sequences,
                definedWhen: { .infix(.isIn, $0[1], .infix(.range, .int(0), .infix(.minus, Self.len($0[0]), .int(1)))) })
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
                tla: { .ifThenElse(.infix(.isIn, $0[1], .prefix(.domain, $0[0])), .apply($0[0], [$0[1]]), none.value) },
                usesNone: !none.isString)
        case .dictValueOrDefault:
            Rule(tla: { .ifThenElse(.infix(.isIn, $0[1], .prefix(.domain, $0[0])), .apply($0[0], [$0[1]]), $0[2]) })
        // `@@` keeps the left side where both have the key, so this replaces or adds.
        case .dictSetting: Rule(tla: { .infix(.functionMerge, .infix(.functionPair, $0[1], $0[2]), $0[0]) }, module: .tlc)
        case .dictRemoving: Rule(tla: { .call(Prelude.removingKey.name, [$0[0], $0[1]]) }, prelude: .removingKey)
        // The values, as a set. `Translator` writes this one itself: it binds a name.
        case .dictValues: Rule(tla: { $0[0] })
        case .dictKeys: Rule(tla: { .prefix(.domain, $0[0]) })
        case .dictCount: Rule(tla: { .call(TLAName("Cardinality")!, [.prefix(.domain, $0[0])]) }, module: .finiteSets)
        case .dictIsEmpty: Rule(tla: { .infix(.equal, .prefix(.domain, $0[0]), .set([])) })
        case .dictAll, .totalMapAll: Rule(tla: { .functionSet($0[0], $0[1]) })
        case .mapSum:
            Rule(tla: { .call(Prelude.mapSum.name, $0 + [.int(0)]) }, module: .integers,
                definedWhen: { .infix(.subsetOrEqual, $0[1], .prefix(.domain, $0[0])) }, prelude: .mapSum)
        case .foldSum: Rule(tla: { .call(Prelude.foldSum.name, $0) }, module: .sequences, prelude: .foldSum)
        case .foldProduct: Rule(tla: { .call(Prelude.foldProduct.name, $0) }, module: .sequences, prelude: .foldProduct)
        case .sequences: Rule(tla: { .call(TLAName("Seq")!, $0) }, module: .sequences)
        case .zeroBasedWords: Rule(tla: { .call(Prelude.zeroBasedWords.name, $0) }, module: .integers, prelude: .zeroBasedWords)
        case .arrays, .sortedArrays:
            Rule(tla: { .call(self == .arrays ? Prelude.arrays.name : Prelude.sortedArrays.name, $0) }, module: .integers,
                definedWhen: { .infix(.subsetOrEqual, $0[1], .name(TLAName("Nat")!)) },
                prelude: self == .arrays ? .arrays : .sortedArrays)
        case .fixedDomain: Rule(tla: { $0[0] })
        case .replacingValue:
            Rule(tla: { .except($0[0], index: $0[1], $0[2]) }, definedWhen: { .infix(.isIn, $0[1], .prefix(.domain, $0[0])) })
        // An optional that holds a value is written as the value.
        case .optionalSome: Rule(tla: { $0[0] })
        case .optionalIsNil: Rule(tla: { .infix(.equal, $0[0], none.value) }, usesNone: !none.isString)
        case .optionalUnwrap:
            Rule(tla: { $0[0] }, definedWhen: { .infix(.notEqual, $0[0], none.value) }, usesNone: !none.isString)
        case .arrayAppending: Rule(tla: { .call(TLAName("Append")!, [$0[0], $0[1]]) }, module: .sequences)
        }
    }
}
