import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StateConstructionIdentityModel {
    enum Status: String, NoneEncodedOptionalElement, Sendable {
        case ready
    }

    var changed = 0
    var untouched = 8
    var decoy = 30
    var status: Status? = .ready
    var absent: Status? = nil
    @Control var control = 7
    @Control var otherControl = 19
    @Control var queue: [Int] = [3, 5]

    @Initial @Invariant("ValidStart") var validStart: Bool { untouched == 8 }

    @Action("Choose") mutating func choose() throws {
        let picked = try oneOf(1...2)
        try require(picked == 2)
        changed = picked
        status = nil
    }
}
