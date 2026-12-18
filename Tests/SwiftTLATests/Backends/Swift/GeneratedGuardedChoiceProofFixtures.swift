import SwiftTLA
import SwiftTLAMacros

/// From 0 the action chooses 1 or 2; afterwards its guard is false.
@TLAModel
struct GeneratedGuardedChoiceProofModel {
    private(set) var selected: Int = 0

    @Action("choose") mutating func choose() throws {
        try require(selected == 0)
        let value = try oneOf(1...2)
        selected = value
    }
}
