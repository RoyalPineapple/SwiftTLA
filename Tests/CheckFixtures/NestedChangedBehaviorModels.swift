import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConfiguredBoundaryChime {
    @Outputs enum Output: Hashable, Sendable { case counted(value: Int) }

    let debugLimit: Int
    let reply: Int
    private(set) var rang = false
    private(set) var debug = 0

    @Action mutating func ring() throws {
        try #when(!rang)
        let bit = try #oneOf(0...debugLimit)
        debug = bit
        rang = true
        outputs.counted(value: reply)
    }
}

@TLAModel
struct ConfiguredBoundaryRelay {
    @Outputs enum Output: Hashable, Sendable { case counted(value: Int) }

    @Linked var chime = ConfiguredBoundaryChime(debugLimit: 1, reply: 1)
    private(set) var started = false
    private(set) var debug = 0

    @Action mutating func begin() throws {
        try #when(!started)
        let bit = try #oneOf(0...1)
        debug = bit
        started = true
        try $chime.send(.ring)
    }

    @Outputs(of: \Self.$chime)
    private mutating func receive(_ reply: ConfiguredBoundaryChime.Output) {
        switch reply {
        case .counted(let value): outputs.counted(value: value)
        }
    }
}

@TLAModel
struct ConfiguredBoundaryRoot {
    @Linked var relay = ConfiguredBoundaryRelay()
    private(set) var started = false
    private(set) var answer = 0

    @Action mutating func begin() throws {
        try #when(!started)
        started = true
        try $relay.send(.begin)
    }

    @Outputs(of: \Self.$relay)
    private mutating func receive(_ reply: ConfiguredBoundaryRelay.Output) {
        switch reply {
        case .counted(let value): answer = value
        }
    }

    @Reachable var firstReply: Bool { answer == 1 }
    @Reachable var secondReply: Bool { answer == 2 }
}
