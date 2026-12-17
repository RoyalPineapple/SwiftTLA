import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DispatchChoiceMatrix {
    var mode: Int = anyOf(0...3)
    var receipt = 0
    var unchanged = 17

    @Action("choose") mutating func choose() {
        let branch = oneOf(1...2)
        record(branch)
    }

    @Action("chooseExplicitly") mutating func chooseExplicitly(@In(1...2) branch: Int) {
        record(branch)
    }

    private mutating func record(_ branch: Int) {
        require(mode > 0 && receipt == 0)
        if branch == 1 {
            receipt = 6
        } else {
            require(mode != 1)
            receipt = mode == 2 ? 6 : 8
        }
    }
}

@TLAModel
struct DispatchWithFrozenSearch {
    var stage = 0
    var bins: [String: Int] = ["only": 0]
    var unchanged = 17

    @Action("recordGoal") mutating func recordGoal() {
        require(stage == 0)
        bins.updateValue(1, forKey: "only")
        stage = 1
    }

    @Action("changeAfterGoal") mutating func changeAfterGoal() {
        require(stage == 1)
        bins.updateValue(2, forKey: "only")
        stage = 2
    }
}
