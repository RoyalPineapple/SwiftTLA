import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct FiniteChime {
    @Outputs enum Output: Hashable, Sendable { case counted(value: Int) }

    private(set) var count = 0
    private(set) var debug = 0

    @Action mutating func ring() throws {
        try #when(count < 2)
        let bit = try #oneOf(0...1)
        debug = bit
        count += 1
        outputs.counted(value: count)
    }

    @Invariant var withinLimit: Bool { count <= 2 }
}

@TLAModel
struct FiniteDoorbell {
    private(set) var presses = 0
    private(set) var confirmed = 0
    @Linked var chime = FiniteChime()

    @Action mutating func press() throws {
        try #when(presses < 2)
        presses += 1
        try $chime.send(.ring)
    }

    @Outputs(of: \Self.$chime)
    private mutating func receive(_ reply: FiniteChime.Output) {
        switch reply {
        case .counted(let value): confirmed = value
        }
    }

    @Invariant var accounted: Bool { confirmed <= presses }
    @Reachable var both: Bool { confirmed == 2 }
}

@TLAModel
struct TwoReplies {
    @Outputs enum Output: Hashable, Sendable { case counted(value: Int) }

    private(set) var debug = 0

    @Action mutating func ask() throws {
        let bit = try #oneOf(0...1)
        let reply = try #oneOf(1...2)
        debug = bit
        outputs.counted(value: reply)
    }
}

@TLAModel
struct RejectSecond {
    private(set) var sent = false
    private(set) var answer = 0
    @Linked var server = TwoReplies()

    @Action mutating func request() throws {
        try #when(!sent)
        sent = true
        try $server.send(.ask)
    }

    @Outputs(of: \Self.$server)
    private mutating func receive(_ reply: TwoReplies.Output) {
        switch reply {
        case .counted(let value): answer = value
        }
    }

    @Invariant var acceptsOnlyOne: Bool { answer != 2 }
}

/// The external rows agree on put(0) and refusal of put(1). Only an
/// internal put(2) can distinguish the two otherwise equivalent states.
@TLAModel
struct NarrowLinkedService {
    @Outputs enum Output: Hashable, Sendable { case hit }
    private(set) var primed = false

    @Action mutating func put(@In(0...1) value: Int) throws {
        try #when(value != 1)
        if value == 0 {
            primed = true
        } else if primed {
            outputs.hit()
        }
    }
}

@TLAModel
struct NarrowLinkedOwner {
    let highest: Int
    @Linked var receiver = NarrowLinkedService()
    private(set) var hit = false

    init(highest: Int) {
        self.highest = highest
    }

    @Action mutating func post(@In(0...2) value: Int) throws {
        try #when(value <= highest)
        try $receiver.send(.put(value: value))
    }

    @Outputs(of: \Self.$receiver)
    private mutating func receive(_ event: NarrowLinkedService.Output) {
        switch event {
        case .hit: hit = true
        }
    }

    @Invariant var noHit: Bool { !hit }
}
