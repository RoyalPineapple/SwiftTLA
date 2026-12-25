import SwiftTLA
import SwiftTLAMacros

/// A bell that only counts its rings.
@TLAModel
struct UnevenBell {
    private(set) var rings = 0
    @Action mutating func ring() { rings += 1 }
}

/// A step whose branches send different counts: a loud press rings the bell, a quiet one does not. Both wait for room
/// for the loud one, so a quiet press waits while a ring is in the bell's mailbox.
@TLAModel
struct UnevenDesk {
    @Linked(capacity: 1) var bell = UnevenBell()
    private(set) var log: [Int] = []
    @Action mutating func press(@In(0...1) loud: Int) throws {
        try #when(log.count < 2)
        log.append(loud)
        if loud == 1 {
            try $bell.send(.ring)
        }
    }
}

/// The same uneven step, sending through `self.$bell`.
@TLAModel
struct SelfSendDesk {
    @Linked(capacity: 1) var bell = UnevenBell()
    private(set) var phase = 0
    private(set) var poked = false
    @Action mutating func poke() throws {
        try #when(!poked && phase == 0)
        poked = true
        try $bell.send(.ring)
    }
    @Action mutating func step() throws {
        try #when(phase < 2)
        if phase == 1 { try self.$bell.send(.ring) }
        phase += 1
    }
}

/// The same uneven step, with a helper of the action's name declared first.
@TLAModel
struct ShadowedStepDesk {
    @Linked(capacity: 1) var bell = UnevenBell()
    private(set) var phase = 0
    private(set) var poked = false
    @Action mutating func poke() throws {
        try #when(!poked && phase == 0)
        poked = true
        try $bell.send(.ring)
    }
    private mutating func step(_ by: Int) {
        phase += by
    }
    @Action mutating func step() throws {
        try #when(phase < 2)
        if phase == 1 { try $bell.send(.ring) }
        phase += 1
    }
}

/// The same, with the action's attribute written with its module.
@TLAModel
struct ModuleAttributeDesk {
    @Linked(capacity: 1) var bell = UnevenBell()
    private(set) var phase = 0
    private(set) var poked = false
    @Action mutating func poke() throws {
        try #when(!poked && phase == 0)
        poked = true
        try $bell.send(.ring)
    }
    private mutating func step(_ by: Int) {
        phase += by
    }
    @SwiftTLAMacros.Action mutating func step() throws {
        try #when(phase < 2)
        if phase == 1 { try $bell.send(.ring) }
        phase += 1
    }
}

/// The same, with the action's name in backticks.
@TLAModel
struct BacktickStepDesk {
    @Linked(capacity: 1) var bell = UnevenBell()
    private(set) var phase = 0
    private(set) var poked = false
    @Action mutating func poke() throws {
        try #when(!poked && phase == 0)
        poked = true
        try $bell.send(.ring)
    }
    @Action mutating func `step`() throws {
        try #when(phase < 2)
        if phase == 1 { try $bell.send(.ring) }
        phase += 1
    }
}
