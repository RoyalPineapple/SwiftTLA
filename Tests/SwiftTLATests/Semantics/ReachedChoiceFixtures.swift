import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReachedChoiceModel {
    var ready: Bool = false
    var choices: [Bool] = []
    var count: Int = 0

    @Action("step")
    mutating func step() {
        require(count == 0)
        if ready, SwiftTLA.oneOf(choices) {
            count += 1
        } else {
            count += 2
        }
    }
}

@TLAModel
struct ChainedChoiceModel {
    var preferred: Bool = false
    var divisor: Int = 1
    var first: [Bool] = []
    var second: [Bool] = []
    var count: Int = 0

    @Action("step")
    mutating func step() {
        require(count == 0)
        if preferred {
            count = 10
        } else if 1 / divisor > 0, oneOf(first), SwiftTLA.oneOf(second) {
            count = 20
        } else {
            count = 30
        }
        count += 1
    }
}
