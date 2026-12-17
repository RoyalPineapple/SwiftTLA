import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OrderedCandidateChoices {
    var first: Int = 0
    var second: Int = 0
    var previous: Int = -1

    @Action("pick") mutating func pick() throws {
        let selected = try oneOf(1...2)
        let other = try oneOf(1...2)
        try require(selected != 2 || other != 1)
        previous = first
        first = selected
        second = other
    }
}
