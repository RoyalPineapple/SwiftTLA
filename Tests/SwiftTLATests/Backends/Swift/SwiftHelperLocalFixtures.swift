import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// `select` divides before it decides, so calling it with a zero divisor fails even where its result is unused.
/// `eager` reaches that failure; `skipped` guards the call; `success` divides by a nonzero value.
@TLAModel
struct SwiftHelperLocalsModel {
    private(set) var dividend: Int = 5
    private(set) var divisor: Int = 0
    private(set) var result: Int = 0

    static func select(_ dividend: Int, by divisor: Int) -> Int {
        let quotient = dividend / divisor
        return dividend == 5 ? 7 : quotient
    }

    @Action mutating func eager() {
        result = Self.select(dividend, by: divisor)
    }

    @Action mutating func skipped() {
        result = divisor == 0 ? 7 : Self.select(dividend, by: divisor)
    }

    @Action mutating func success() {
        result = Self.select(dividend, by: divisor + 1)
    }
}
