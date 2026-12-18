import SwiftTLA
import SwiftTLAMacros

/// Products and differences beyond 32 bits, computed once.
@TLAModel
struct WideIntegerArithmeticModel {
    private(set) var input: Int = 65_535
    private(set) var negative: Int = -4_294_901_760
    private(set) var product: Int = 0
    private(set) var difference: Int = 0
    private(set) var computed: Bool = false

    @Action("compute") mutating func compute() throws {
        try require(!computed)
        product = input * input
        difference = negative - input
        computed = true
    }

    @Invariant("ExpectedResult") var expectedResult: Bool {
        !computed || (product == 4_294_836_225 && difference == -4_294_967_295)
    }
}

/// From `Int.max` the subtraction overflows, from `Int.min` the multiplication. Only the export is checked: the
/// action runs as the author's Swift method, where an overflow stops the process.
@TLAModel
struct WideIntegerOverflowModel {
    private(set) var operand: Int = anyOf(Set([Int.min, Int.max]))
    private(set) var minusOne: Int = -1
    private(set) var result: Int = 0

    @Action("compute") mutating func compute() {
        result = operand - minusOne
        result = operand * minusOne
    }
}

/// Products at the signed limits: two starts reach `Int.min` and `Int.max - 7`, the other two overflow.
@TLAModel
struct WideProductLimitModel {
    private(set) var operand: Int = anyOf(Set([
        -1_152_921_504_606_846_977, -1_152_921_504_606_846_976,
        1_152_921_504_606_846_975, 1_152_921_504_606_846_976
    ]))
    private(set) var result: Int = 0
    private(set) var computed: Bool = false

    @Action("multiply") mutating func multiply() throws {
        try require(!computed)
        result = operand * 8
        computed = true
    }

    @Invariant("ProductAtLimit") var productAtLimit: Bool {
        !computed || result == (operand < 0 ? Int.min : Int.max - 7)
    }
}
