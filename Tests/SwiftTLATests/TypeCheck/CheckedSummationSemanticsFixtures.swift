import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CheckedSummationOverflowModel: Sendable {
    var values: [Int: Int] = [0: 9223372036854775807, 1: 1, 2: 1]
    var total: Int = 0

    @Action("sum")
    mutating func calculate() {
        total = sum(values, over: Set<Int>([0, 1, 2]))
    }
}

@TLAModel
struct CheckedSummationMissingFunctionValueModel: Sendable {
    var values: [Int: Int] = [0: 2]
    var total: Int = 0

    @Action("sum")
    mutating func calculate() {
        total = sum(values, over: Set<Int>([0, 1]))
    }
}
