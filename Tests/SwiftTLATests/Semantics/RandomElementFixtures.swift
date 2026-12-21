import SwiftTLA
import SwiftTLAMacros

/// Each combination of the two choices is a separate successor.
@TLAName("AuthoredPairChoice") @TLAModel
struct AuthoredPairChoiceModel {
    private(set) var chosen: Int = 0
    private(set) var drawn: Int = 0

    @Action mutating func draw() throws {
        try #when(chosen == 0)
        let choice = try #oneOf(1...2)
        let second = try #oneOf(10...19)
        chosen = choice
        drawn = second
    }
}
