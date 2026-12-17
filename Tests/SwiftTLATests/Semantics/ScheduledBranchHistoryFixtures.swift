import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScheduledBranchHistoryMatrix {
    var mode: Int = anyOf(0...5)
    var x: Int = 0
    var y: Int = 0
    var result: Int = 0
    var zero: Int = 0

    @Action("pick") mutating func pick() {
        prefix()
        branches()
    }

    @Action("pickTree") mutating func pickTree() throws {
        prefix()
        let candidate = try oneOf(0...1)
        try require(candidate == 0)
        branches()
    }

    @Action("plain") mutating func plain() {
        prefix()
    }

    private mutating func prefix() {
        x = 8
        x = 7
        result = 1 / (mode == 0 ? 0 : 1)
    }

    private mutating func branches() {
        if mode < 4 {
            if mode == 1 {
                y = 2
                result = 1 / zero
            } else if mode == 2 {
                y = 8
                result = 1 / zero
            } else {
                y = 8
                result = 1 / zero
            }
        } else {
            y = 6
            result = 1 / (mode == 5 ? 1 : 0)
        }
    }
}
