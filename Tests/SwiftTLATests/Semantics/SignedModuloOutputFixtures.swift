import SwiftTLA
import SwiftTLAMacros

/// Swift remainder with negative dividends and divisors. `minimum % minusOne` overflows and stops the program.
@TLAModel
struct SignedModuloOutputModel {
    private(set) var dividend: Int = -5
    private(set) var remainder: Int = 0
    private(set) var minimum: Int = Int.min
    private(set) var minusOne: Int = -1

    @Action mutating func modulo() { remainder = dividend % 2 }

    @Action mutating func literalModulo() { remainder = -5 % 2 }

    @Action mutating func negativeModulo() { remainder = 3 % -2 }

    @Action mutating func overflowRemainder() { remainder = minimum % minusOne }
}
