import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CheckingLevelInvariantModel {
    private(set) var value: Int = 0

    @Action("advance") mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @Invariant("BeforeThirdState") var beforeThirdState: Bool { Checking.level < 3 }
}
