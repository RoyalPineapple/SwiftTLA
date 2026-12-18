import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DispatchChoiceMatrix {
    private(set) var mode: Int = anyOf(0...3)
    private(set) var receipt = 0
    private(set) var unchanged = 17

    @Action("choose") mutating func choose() throws {
        let branch = try oneOf(1...2)
        try record(branch)
    }

    @Action("chooseExplicitly") mutating func chooseExplicitly(@In(1...2) branch: Int) throws {
        try record(branch)
    }

    private mutating func record(_ branch: Int) throws {
        try require(mode > 0 && receipt == 0)
        if branch == 1 {
            receipt = 6
        } else {
            try require(mode != 1)
            receipt = mode == 2 ? 6 : 8
        }
    }
}

@TLAModel
struct DispatchWithFrozenSearch {
    private(set) var stage = 0
    private(set) var bins: [String: Int] = ["only": 0]
    private(set) var unchanged = 17

    @Action("recordGoal") mutating func recordGoal() throws {
        try require(stage == 0)
        bins.updateValue(1, forKey: "only")
        stage = 1
    }

    @Action("changeAfterGoal") mutating func changeAfterGoal() throws {
        try require(stage == 1)
        bins.updateValue(2, forKey: "only")
        stage = 2
    }
}
