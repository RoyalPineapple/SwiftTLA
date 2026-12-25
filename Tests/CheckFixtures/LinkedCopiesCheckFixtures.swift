import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LinkedCopiesRoom {
    @Linked var lamps: [MemberID<CopiesLamp>: CopiesLamp] = [:]
    private(set) var answered = false

    @Action mutating func start(_ id: MemberID<CopiesLamp>) throws {
        try #when($lamps[id] == nil)
        $lamps.insert(CopiesLamp(), forKey: id)
        try $lamps[id]?.send(.toggle)
    }

    @Outputs(of: \Self.$lamps)
    private mutating func lampSaid(_ output: CopiesLamp.Output, from id: MemberID<CopiesLamp>) {
        switch output {
        case .switched(let on): answered = on && $lamps[id] != nil
        }
    }

    @Invariant var unanswered: Bool { !answered }
}
