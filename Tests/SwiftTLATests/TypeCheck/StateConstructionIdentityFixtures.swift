import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StateConstructionIdentityModel {
    enum Status: String, NoneEncodedOptionalElement, Sendable {
        case ready
    }

    private(set) var changed = 0
    private(set) var untouched = 8
    private(set) var decoy = 30
    private(set) var status: Status? = .ready
    private(set) var absent: Status? = nil
    @Control private(set) var control = 7
    @Control private(set) var otherControl = 19
    @Control private(set) var queue: [Int] = [3, 5]

    @Initial @TLAName("ValidStart") @Invariant var validStart: Bool { untouched == 8 }

    @TLAName("Choose") @Action mutating func choose() throws {
        let picked = try oneOf(1...2)
        try require(picked == 2)
        changed = picked
        status = nil
    }
}
