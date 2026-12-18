import SwiftTLA
import SwiftTLAMacros

/// `competingFailures` passes an overflowing and a dividing-by-zero argument to a helper that reads only its second
/// parameter. The machine runs it as Swift, which traps, so only its export is tested.
@TLAModel
struct SwiftHelperArgumentsModel: Sendable {
    private(set) var largest: Int = 9_223_372_036_854_775_807
    private(set) var divisor: Int = 0
    private(set) var result: Int = 0

    static func second(_ first: Int, _ second: Int) -> Int { second }

    @Action("competingFailures") mutating func competingFailures() {
        result = Self.second(largest + 1, 1 / divisor)
    }

    @Action("skipped") mutating func skipped() {
        result = divisor == 0 ? 7 : Self.second(largest + 1, 1 / divisor)
    }

    @Action("success") mutating func success() {
        result = Self.second(largest, 7)
    }
}
