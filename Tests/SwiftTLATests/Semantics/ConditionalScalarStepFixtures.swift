import SwiftTLA
import SwiftTLAMacros

/// Scans the configured input with a cursor. The loop step writes scalars only, under conditions, and
/// each arm can fail in a different operand: an index outside the input, an overflow in a condition,
/// an overflow in an assignment. `settle` is disabled for a total that is not positive, and its two
/// assignments can both fail.
@TLAModel
struct ConditionalScalarScan {
    @TLADomain(Sequences(of: IntRange(-1, through: 3))) package let input: [Int]

    private(set) var cursor: Int = anyOf(0...1)
    private(set) var total: Int = anyOf(Set([0, 3, 9_223_372_036_854_775_807]))
    private(set) var bound: Int = anyOf(0...3)
    private(set) var parked: Int = 0

    @Process("scan", label: "ConditionalScalarScan")
    private static func run() async throws {
        while try await scan() {}
        try await settle()
    }

    private mutating func scan() -> Bool {
        if cursor < bound {
            if input[cursor] < 0 {
                total += total
                cursor += 1
            } else if total + input[cursor] > 5 {
                total = 0
                cursor += 1
            } else {
                total += input[cursor]
                cursor += 1
            }
            return true
        } else {
            return false
        }
    }

    private mutating func settle() throws {
        try require(total > 0)
        total += total
        parked = input[bound - 1]
    }
}
