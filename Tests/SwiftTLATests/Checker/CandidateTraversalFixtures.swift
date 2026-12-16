import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OrderedCandidateChoices {
    var first: Int = 0
    var second: Int = 0
    var previous: Int = -1

    @Action("pick") mutating func pick() {
        let selected = oneOf(1...2)
        let other = oneOf(1...2)
        require(selected != 2 || other != 1)
        previous = first
        first = selected
        second = other
    }
}
