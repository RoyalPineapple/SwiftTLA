import SwiftTLAIntegerEncoding

/// Definitions a module carries when it uses a Swift word that TLA+ spells differently. A module
/// gets only the ones it uses, and the ones those need.
enum Prelude: CaseIterable {
    /// Swift's `/` rounds toward zero and `%` takes the sign of the dividend. TLA+'s `\div`
    /// rounds down. The two agree on operands that are not negative, so the definitions divide
    /// absolute values and put the sign back.
    case absolute, quotient, remainder
    /// The least and the greatest member of a set of integers that is not empty.
    case minimum, maximum
    /// The UTF-8 bytes of a formal string, in their original order.
    case utf8
    /// A sequence with the same value at each index.
    case repeated
    /// A finite union of function sets, one per requested length.
    case zeroBasedWords
    case arrays, sortedArrays
    case mapSum
    /// A sequence back to front.
    case reversed
    /// The elements of successive sequences in order, preserving repetitions.
    case flatten
    /// The members of a set of integers as a sequence, least first.
    case sorted
    /// A sequence of integers, least first.
    case sortedSequence
    /// A function without one key of its domain; the same function when the key is not there.
    case removingKey

    /// The preferred spelling before Names reserves an identifier for nil.
    static let none = TLAName(known: "None")
    static let names = allCases.map(\.name)

    var name: TLAName {
        switch self {
        case .absolute: TLAName(known: "SwiftAbs")
        case .quotient: TLAName(known: "SwiftDiv")
        case .remainder: TLAName(known: "SwiftRem")
        case .minimum: TLAName(known: "SwiftMin")
        case .maximum: TLAName(known: "SwiftMax")
        case .utf8: TLAName(known: "SwiftUTF8")
        case .repeated: TLAName(known: "SwiftRepeated")
        case .mapSum: TLAName(known: "SwiftMapSum")
        case .zeroBasedWords: TLAName(known: "SwiftWords")
        case .arrays: TLAName(known: "SwiftArrays")
        case .sortedArrays: TLAName(known: "SwiftSortedArrays")
        case .flatten: TLAName(known: "SwiftFlatten")
        case .reversed: TLAName(known: "SwiftReversed")
        case .sorted: TLAName(known: "SwiftSorted")
        case .sortedSequence: TLAName(known: "SwiftSortedSeq")
        case .removingKey: TLAName(known: "SwiftRemovingKey")
        }
    }

    var recursiveArity: Int? {
        switch self {
        case .flatten: 1
        case .mapSum: 3
        default: nil
        }
    }

    /// The definitions this one is written with.
    var needs: [Prelude] {
        switch self {
        case .quotient: [.absolute]
        case .remainder: [.quotient]
        default: []
        }
    }

    /// `used` and everything it needs, in the order a module declares them.
    static func closure(of used: Set<Prelude>) -> [Prelude] {
        var all = used
        var waiting = Array(used)
        while let next = waiting.popLast() {
            for needed in next.needs where all.insert(needed).inserted { waiting.append(needed) }
        }
        return allCases.filter(all.contains)
    }

    /// `fresh` gives a name no declaration of the module has: SANY refuses a parameter or a bound
    /// variable that is also a definition, and a model may well have a property called `a`.
    func declaration(fresh: (String) -> TLAName, words: ConfiguredInteger?) -> TLADeclaration {
        let n = fresh("n"), a = fresh("a"), b = fresh("b"), s = fresh("s"), i = fresh("i")
        let x = fresh("x"), y = fresh("y"), d = fresh("d"), k = fresh("k")
        func negative(_ name: TLAName) -> TLA { .infix(.less, .name(name), .int(0)) }
        func extreme(_ order: TLAInfixOperator) -> TLA {
            .choose(x, in: .name(s), .quantified(.forAll, y, in: .name(s), .infix(order, .name(x), .name(y))))
        }
        switch self {
        case .absolute:
            return .define(name, parameters: [n], as: .ifThenElse(negative(n), .prefix(.negate, .name(n)), .name(n)))
        case .quotient:
            let magnitude = TLA.infix(.integerDivision, .call(Prelude.absolute.name, [.name(a)]), .call(Prelude.absolute.name, [.name(b)]))
            return .define(
                name, parameters: [a, b], as: .ifThenElse(.infix(.equal, negative(a), negative(b)), magnitude, .prefix(.negate, magnitude)))
        case .remainder:
            return .define(
                name, parameters: [a, b],
                as: .infix(.minus, .name(a), .infix(.times, .name(b), .call(Prelude.quotient.name, [.name(a), .name(b)]))))
        case .utf8: return .define(name, parameters: [s], as: Self.utf8Bytes(s, fresh: fresh))
        case .minimum: return .define(name, parameters: [s], as: extreme(.lessOrEqual))
        case .maximum: return .define(name, parameters: [s], as: extreme(.greaterOrEqual))
        case .repeated:
            return .define(name, parameters: [x, n], as: .function(i, in: .infix(.range, .int(1), .name(n)), .name(x)))
        case .mapSum:
            // As in Swift, cancel opposite signs first. A sum in range cannot
            // overflow just because the keys were visited in a different order.
            let value = TLA.apply(.name(d), [.name(i)])
            let zero = words == nil ? TLA.int(0) : ConfiguredInteger.word(0)
            func less(_ lhs: TLA, _ rhs: TLA) -> TLA {
                if let words { return .call(TLAName(known: words.less), [lhs, rhs]) }
                return .infix(.less, lhs, rhs)
            }
            let positive = words == nil ? TLA.infix(.greater, value, zero) : less(zero, value)
            let opposite = TLA.ifThenElse(less(.name(n), zero), positive, less(value, zero))
            let candidates = TLA.filter(i, in: .name(s), opposite)
            let domain = TLA.ifThenElse(.infix(.equal, .name(a), .set([])), .name(s), .name(a))
            let pick = TLA.choose(x, in: domain, .bool(true))
            let remaining = TLA.infix(.setDifference, .name(s), .set([.name(k)]))
            let operand = TLA.apply(.name(d), [.name(k)])
            func next(_ total: TLA) -> TLA { .call(name, [.name(d), remaining, total]) }
            let done: TLA, advance: TLA
            if let words {
                let arguments: [TLA] = [.name(n), operand]
                done = .tuple([.bool(true), .name(n)])
                advance = .ifThenElse(.call(TLAName(known: words.canAdd), arguments), next(.call(TLAName(known: words.add), arguments)),
                    .tuple([.bool(false), zero]))
            } else {
                done = .name(n)
                advance = next(.infix(.plus, .name(n), operand))
            }
            let step = TLA.letIn(a, candidates, .letIn(k, pick, advance))
            return .define(name, parameters: [d, s, n], as: .ifThenElse(.infix(.equal, .name(s), .set([])), done, step))
        case .zeroBasedWords:
            let positions = TLA.infix(.range, .int(0), .infix(.minus, .name(n), .int(1)))
            let choices = TLA.functionSet(positions, .name(a))
            let lengths = TLA.infix(.range, .int(0), .name(b))
            return .define(name, parameters: [a, b], as: .prefix(.bigUnion, .map(choices, n, in: lengths)))
        case .arrays, .sortedArrays:
            // At length zero the function set has exactly the empty sequence, even with no alphabet.
            var choices = TLA.functionSet(.infix(.range, .int(1), .name(n)), .name(a))
            if self == .sortedArrays {
                let previous = TLA.apply(.name(s), [.infix(.minus, .name(i), .int(1))])
                let ordered = TLA.infix(.lessOrEqual, previous, .apply(.name(s), [.name(i)]))
                choices = .filter(s, in: choices, .quantified(.forAll, i, in: .infix(.range, .int(2), .name(n)), ordered))
            }
            return .define(name, parameters: [a, b], as: .prefix(.bigUnion, .map(choices, n, in: .name(b))))
        case .flatten:
            let empty = TLA.infix(.equal, .name(s), .tuple([]))
            let head = TLA.call(TLAName(known: "Head"), [.name(s)])
            let rest = TLA.call(name, [.call(TLAName(known: "Tail"), [.name(s)])])
            return .define(name, parameters: [s], as: .ifThenElse(empty, .tuple([]), .infix(.concatenation, head, rest)))
        case .reversed:
            let length = TLA.call(TLAName(known: "Len"), [.name(s)])
            let mirrored = TLA.infix(.minus, .infix(.plus, length, .int(1)), .name(i))
            return .define(name, parameters: [s], as: .function(i, in: .infix(.range, .int(1), length), .apply(.name(s), [mirrored])))
        case .sorted:
            // Exactly one sequence holds every member once in rising order, so the choice is fixed.
            let f = fresh("f"), j = fresh("j")
            func at(_ index: TLAName) -> TLA { .apply(.name(f), [.name(index)]) }
            let positions = TLA.infix(.range, .int(1), .call(TLAName(known: "Cardinality"), [.name(s)]))
            let rising = TLA.quantified(
                .forAll, i, in: positions,
                .quantified(.forAll, j, in: positions, .infix(.implies, .infix(.less, .name(i), .name(j)), .infix(.less, at(i), at(j)))))
            return .define(name, parameters: [s], as: .choose(f, in: .functionSet(positions, .name(s)), rising))
        case .sortedSequence:
            return .define(
                name, parameters: [s], as: .call(TLAName(known: "SortSeq"), [.name(s), .lambda([a, b], .infix(.less, .name(a), .name(b)))]))
        case .removingKey:
            let kept = TLA.infix(.setDifference, .prefix(.domain, .name(d)), .set([.name(k)]))
            return .define(name, parameters: [d, k], as: .function(x, in: kept, .apply(.name(d), [.name(x)])))
        }
    }
}
