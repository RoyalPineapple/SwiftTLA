import SwiftTLA
import SwiftTLAMacros

// The members of the wired systems in `WiredSystemFixtures.swift`: ordinary models at file scope, in a file of their
// own. A system names each one by its type.

@TLAModel
struct Phone {
    @Outputs enum Output: Hashable, Sendable { case pairRequest }

    enum PhoneState: String, CaseIterable, FiniteTLAValueDomain {
        case idle, waiting, paired
        static var defaultValue: Self { .idle }
        static let finiteValues = allCases
    }

    fileprivate(set) var state: PhoneState = .idle

    @Action mutating func tapPair() throws {
        try #when(state == .idle)
        state = .waiting
        outputs.pairRequest()
    }

    @Action mutating func paired() throws {
        try #when(state == .waiting)
        state = .paired
    }

    @Action mutating func rejected() throws {
        try #when(state == .waiting)
        state = .idle
    }
}

@TLAModel
struct Device {
    @Outputs enum Output: Hashable, Sendable { case check, accepted, refused }

    enum DeviceState: String, CaseIterable, FiniteTLAValueDomain {
        case free, checking, bound
        static var defaultValue: Self { .free }
        static let finiteValues = allCases
    }

    fileprivate(set) var state: DeviceState = .free

    @Action mutating func pairRequested() throws {
        try #when(state == .free)
        state = .checking
        outputs.check()
    }

    @Action mutating func allowed() throws {
        try #when(state == .checking)
        state = .bound
        outputs.accepted()
    }

    @Action mutating func denied() throws {
        try #when(state == .checking)
        state = .free
        outputs.refused()
    }
}

@TLAModel
struct Server {
    @Outputs enum Output: Hashable, Sendable { case allowed, denied }

    fileprivate(set) var blocked = false

    @Action mutating func block() {
        blocked = true
    }

    @Action mutating func check() throws {
        if blocked {
            outputs.denied()
        } else {
            outputs.allowed()
        }
    }
}

@TLAModel
struct ReadingMeter {
    @Outputs enum Output: Hashable, Sendable { case reading(value: Int) }

    fileprivate(set) var ticks = 0

    @Action mutating func tick() throws {
        try #when(ticks < 2)
        ticks += 1
        outputs.reading(value: ticks)
    }
}

@TLAModel
struct ReadingLog {
    fileprivate(set) var last = 0
    fileprivate(set) var total = 0

    @Action mutating func record(@In(1...2) value: Int) {
        last = value
        total += value
    }
}

@TLAModel
struct Bell {
    @Outputs enum Output: Hashable, Sendable { case ring }

    fileprivate(set) var presses = 0

    @Action mutating func press() throws {
        try #when(presses < 2)
        presses += 1
        outputs.ring()
    }
}

@TLAModel
struct Lamp {
    fileprivate(set) var lit = false

    @Action mutating func light() throws {
        try #when(!lit)
        lit = true
    }
}

/// A single press moves from the bell inbox through the outbox to the listener.
/// Neither member has a process, so only a queued message can make this system busy.
@TLAModel
struct DeliveryObserver {
    @Linked var bell = Bell()
    private(set) var pressed = false
    private(set) var heard = false

    @Action mutating func press() throws {
        try #when(!pressed)
        try $bell.send(.press)
        pressed = true
    }

    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: Bell.Output) {
        switch output {
        case .ring: heard = true
        }
    }

    @Temporal var posted: TemporalProperty { .eventually(pressed) }
    @Temporal var drained: TemporalProperty { .eventually(isIdle) }

    private var waitingForRing: Bool { pendingDeliveries.count > 0 }
    @LeadsTo(from: \Self.waitingForRing) var delivered: Bool { heard }
}
