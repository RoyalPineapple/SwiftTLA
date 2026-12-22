import SwiftTLAIntegerEncoding

extension ConfiguredInteger {
    private var quotientAndRemainder: TLAName { TLAName(known: prefix + "QuotientAndRemainder") }

    /// Divide the magnitudes, then restore Swift's signs. The high limb is
    /// signed and unsliced: it can hold 32768 for abs(Int.min) and 65536
    /// when the last doubling passes the dividend. No TLC integer overflows.
    func divisionDeclarations() -> [TLADeclaration] {
        let a = TLAName(known: prefix + "Dividend"), b = TLAName(known: prefix + "Divisor"), pair = TLAName(known: prefix + "Pair")
        let step = TLAName(known: prefix + "DivideStep"), divide = TLAName(known: prefix + "DivideMagnitudes")
        let left = TLA.name(a), right = TLA.name(b), zero = Self.word(0)
        let quotient = TLA.apply(.name(pair), [.int(1)]), remainder = TLA.apply(.name(pair), [.int(2)])
        func plus(_ x: TLA, _ y: TLA) -> TLA { .call(TLAName(known: add), [x, y]) }
        func minus(_ x: TLA, _ y: TLA) -> TLA { .call(TLAName(known: subtract), [x, y]) }
        func below(_ x: TLA, _ y: TLA) -> TLA { .call(TLAName(known: less), [x, y]) }

        // If a = q * (2b) + r, the next quotient bit is one iff r >= b.
        // Pass the recursive pair once, so both results share one division.
        let twice = plus(quotient, quotient)
        let bit = TLA.ifThenElse(below(remainder, right), .tuple([twice, remainder]),
            .tuple([plus(twice, Self.word(1)), minus(remainder, right)]))
        let done = TLA.infix(.or, .infix(.equal, right, zero), below(left, right))
        let next = TLA.call(divide, [left, plus(right, right)])
        let unsigned = TLA.ifThenElse(done, .tuple([zero, left]), .call(step, [right, next]))

        let negative = below(left, zero), divisorNegative = below(right, zero)
        let magnitudes = TLA.call(divide, [
            .ifThenElse(negative, minus(zero, left), left),
            .ifThenElse(divisorNegative, minus(zero, right), right)
        ])
        let signed = TLA.tuple([
            .ifThenElse(.infix(.equal, negative, divisorNegative), quotient, minus(zero, quotient)),
            .ifThenElse(negative, minus(zero, remainder), remainder)
        ])
        return [
            .define(step, parameters: [b, pair], as: bit),
            .recursive(divide, arity: 2),
            .define(divide, parameters: [a, b], as: unsigned),
            .define(quotientAndRemainder, parameters: [a, b], as: .letIn(pair, magnitudes, signed))
        ]
    }

    /// Both / and % trap on Int.min with -1. A failure in either operand
    /// precedes the divisor tests, just as in the other checked operations.
    func division(_ values: [TLA], remainder: Bool, defined: TLA?) -> Translator.Translated {
        let zero = OrderedFailure.record(TLA.tuple([.string("divisionByZero"), .tuple([values[1]])]).syntax)
        let nonzero = TLA.infix(.notEqual, values[1], Self.word(0)).reporting(zero)
        let fits = TLA.infix(.or, .infix(.notEqual, values[0], Self.word(.min)), .infix(.notEqual, values[1], Self.word(-1)))
            .reporting(.overflow(remainder ? "remainder" : "division", values))
        let result = TLA.apply(.call(quotientAndRemainder, values), [.int(remainder ? 2 : 1)])
        return .init(tla: result, defined: Defined.all([defined, nonzero, fits]))
    }
}
