import SwiftTLA
import SwiftTLAMacros

// The members of the wired systems in `WiredSystemFixtures.swift`: ordinary models at file scope, in a file of their
// own. A system names each one by its type.

@Outputs enum PhoneOut: Hashable, Sendable { case pairRequest }
@Outputs enum DeviceOut: Hashable, Sendable { case check, accepted, refused }
@Outputs enum ServerOut: Hashable, Sendable { case allowed, denied }

@TLAModel(outputs: PhoneOut.self)
struct Phone {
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

@TLAModel(outputs: DeviceOut.self)
struct Device {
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

@TLAModel(outputs: ServerOut.self)
struct Server {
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

@Outputs enum MeterOut: Hashable, Sendable { case reading(value: Int) }

@TLAModel(outputs: MeterOut.self)
struct ReadingMeter {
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

@Outputs enum BellOut: Hashable, Sendable { case ring }

@TLAModel(outputs: BellOut.self)
struct Bell {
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
