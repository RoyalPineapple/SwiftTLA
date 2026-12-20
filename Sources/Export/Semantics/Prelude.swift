/// Definitions a module carries when it uses a Swift word that TLA+ spells differently. A module
/// gets only the ones it uses, and the ones those need.
enum Prelude: CaseIterable {
    /// Swift's `/` rounds toward zero and `%` takes the sign of the dividend. TLA+'s `\div`
    /// rounds down. The two agree on operands that are not negative, so the definitions divide
    /// absolute values and put the sign back.
    case absolute, quotient, remainder
    /// The least and the greatest member of a set of integers that is not empty.
    case minimum, maximum
    /// A sequence with the same value at each index.
    case repeated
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

    /// `nil`. It is a model value: the configuration sets it to itself, and TLC treats it as
    /// equal to nothing but itself.
    static let none = TLAName("None")!
    static let names = allCases.map(\.name) + [none]

    var name: TLAName {
        switch self {
        case .absolute: TLAName("SwiftAbs")!
        case .quotient: TLAName("SwiftDiv")!
        case .remainder: TLAName("SwiftRem")!
        case .minimum: TLAName("SwiftMin")!
        case .maximum: TLAName("SwiftMax")!
        case .repeated: TLAName("SwiftRepeated")!
        case .flatten: TLAName("SwiftFlatten")!
        case .reversed: TLAName("SwiftReversed")!
        case .sorted: TLAName("SwiftSorted")!
        case .sortedSequence: TLAName("SwiftSortedSeq")!
        case .removingKey: TLAName("SwiftRemovingKey")!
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
    func declaration(fresh: (String) -> TLAName) -> TLADeclaration {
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
        case .minimum: return .define(name, parameters: [s], as: extreme(.lessOrEqual))
        case .maximum: return .define(name, parameters: [s], as: extreme(.greaterOrEqual))
        case .repeated:
            return .define(name, parameters: [x, n], as: .function(i, in: .infix(.range, .int(1), .name(n)), .name(x)))
        case .flatten:
            let empty = TLA.infix(.equal, .name(s), .tuple([]))
            let head = TLA.call(TLAName("Head")!, [.name(s)])
            let rest = TLA.call(name, [.call(TLAName("Tail")!, [.name(s)])])
            return .define(name, parameters: [s], as: .ifThenElse(empty, .tuple([]), .infix(.concatenation, head, rest)))
        case .reversed:
            let length = TLA.call(TLAName("Len")!, [.name(s)])
            let mirrored = TLA.infix(.minus, .infix(.plus, length, .int(1)), .name(i))
            return .define(name, parameters: [s], as: .function(i, in: .infix(.range, .int(1), length), .apply(.name(s), [mirrored])))
        case .sorted:
            // Exactly one sequence holds every member once in rising order, so the choice is fixed.
            let f = fresh("f"), j = fresh("j")
            func at(_ index: TLAName) -> TLA { .apply(.name(f), [.name(index)]) }
            let positions = TLA.infix(.range, .int(1), .call(TLAName("Cardinality")!, [.name(s)]))
            let rising = TLA.quantified(
                .forAll, i, in: positions,
                .quantified(.forAll, j, in: positions, .infix(.implies, .infix(.less, .name(i), .name(j)), .infix(.less, at(i), at(j)))))
            return .define(name, parameters: [s], as: .choose(f, in: .functionSet(positions, .name(s)), rising))
        case .sortedSequence:
            return .define(
                name, parameters: [s], as: .call(TLAName("SortSeq")!, [.name(s), .lambda([a, b], .infix(.less, .name(a), .name(b)))]))
        case .removingKey:
            let kept = TLA.infix(.setDifference, .prefix(.domain, .name(d)), .set([.name(k)]))
            return .define(name, parameters: [d, k], as: .function(x, in: kept, .apply(.name(d), [.name(x)])))
        }
    }
}
