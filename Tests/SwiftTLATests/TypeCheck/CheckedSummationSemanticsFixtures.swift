import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CheckedSummationOverflowModel: Sendable {
    private(set) var values: [Int: Int] = [0: 9223372036854775807, 1: 1, 2: 1]
    private(set) var total: Int = 0

    @TLAName("sum") @Action
    mutating func calculate() {
        total = sum(values, over: Set<Int>([0, 1, 2]))
    }
}

@TLAModel
struct CheckedSummationMissingFunctionValueModel: Sendable {
    private(set) var values: [Int: Int] = [0: 2]
    private(set) var total: Int = 0

    @TLAName("sum") @Action
    mutating func calculate() {
        total = sum(values, over: Set<Int>([0, 1]))
    }
}
