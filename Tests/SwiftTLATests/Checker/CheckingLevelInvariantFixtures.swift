import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CheckingLevelInvariantModel {
    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @TLAName("BeforeThirdState") @Invariant var beforeThirdState: Bool { Checking.level < 3 }
}
