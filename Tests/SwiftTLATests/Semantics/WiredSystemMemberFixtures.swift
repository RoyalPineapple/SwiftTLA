import SwiftTLA
import SwiftTLAMacros

// The members of the wired systems in `WiredSystemFixtures.swift`: ordinary models at file scope, in a file of their
// own. A system names each one by its type.

@Effects enum PhoneOut: Hashable, Sendable { case pairRequest }
@Effects enum DeviceOut: Hashable, Sendable { case check, accepted, refused }
@Effects enum ServerOut: Hashable, Sendable { case allowed, denied }

@TLAModel(effects: PhoneOut.self)
struct Phone {
    enum PhoneState: String, CaseIterable, FiniteTLAValueDomain {
        case idle, waiting, paired
        static var defaultValue: Self { .idle }
        static let finiteValues = allCases
    }

    fileprivate(set) var state: PhoneState = .idle

    @Action mutating func tapPair() throws {
        try require(state == .idle)
        state = .waiting
        effects.pairRequest()
    }

    @Action mutating func paired() throws {
        try require(state == .waiting)
        state = .paired
    }

    @Action mutating func rejected() throws {
        try require(state == .waiting)
        state = .idle
    }
}

@TLAModel(effects: DeviceOut.self)
struct Device {
    enum DeviceState: String, CaseIterable, FiniteTLAValueDomain {
        case free, checking, bound
        static var defaultValue: Self { .free }
        static let finiteValues = allCases
    }

    fileprivate(set) var state: DeviceState = .free

    @Action mutating func pairRequested() throws {
        try require(state == .free)
        state = .checking
        effects.check()
    }

    @Action mutating func allowed() throws {
        try require(state == .checking)
        state = .bound
        effects.accepted()
    }

    @Action mutating func denied() throws {
        try require(state == .checking)
        state = .free
        effects.refused()
    }
}

@TLAModel(effects: ServerOut.self)
struct Server {
    fileprivate(set) var blocked = false

    @Action mutating func block() {
        blocked = true
    }

    @Action mutating func check() throws {
        if blocked {
            effects.denied()
        } else {
            effects.allowed()
        }
    }
}

@Effects enum MeterOut: Hashable, Sendable { case reading(value: Int) }

@TLAModel(effects: MeterOut.self)
struct ReadingMeter {
    fileprivate(set) var ticks = 0

    @Action mutating func tick() throws {
        try require(ticks < 2)
        ticks += 1
        effects.reading(value: ticks)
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

@Effects enum BellOut: Hashable, Sendable { case ring }

@TLAModel(effects: BellOut.self)
struct Bell {
    fileprivate(set) var presses = 0

    @Action mutating func press() throws {
        try require(presses < 2)
        presses += 1
        effects.ring()
    }
}

@TLAModel
struct Lamp {
    fileprivate(set) var lit = false

    @Action mutating func light() throws {
        try require(!lit)
        lit = true
    }
}
