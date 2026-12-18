import SwiftTLA
import SwiftTLAMacros

@Effects enum PhoneOut: Hashable, Sendable { case pairRequest }
@Effects enum DeviceOut: Hashable, Sendable { case check, accepted, refused }
@Effects enum ServerOut: Hashable, Sendable { case allowed, denied }

/// The phone, device and server of the wiring proposal, as three models and six wires. `PairingByHand` writes the
/// same system by hand as one model, so the two must reach the same states.
///
/// A macro reads only the declaration it is attached to, so the three models are declared inside the system.
@TLAModel
struct Pairing {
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

    private(set) var phone = Phone()
    private(set) var device = Device()
    private(set) var server = Server()

    @Wiring var wires: Wires<Self> {
        Wire(\.phone, .pairRequest, to: \.device, .pairRequested)
        Wire(\.device, .check, to: \.server, .check)
        Wire(\.server, .allowed, to: \.device, .allowed)
        Wire(\.server, .denied, to: \.device, .denied)
        Wire(\.device, .accepted, to: \.phone, .paired)
        Wire(\.device, .refused, to: \.phone, .rejected)
    }

    @Invariant var pairedMeansBound: Bool { phone.state != .paired || device.state == .bound }

    @Temporal var requestIsAnswered: TemporalProperty { .leadsTo(phone.state == .waiting, phone.state != .waiting) }
}

@Effects enum MeterOut: Hashable, Sendable { case reading(value: Int) }

/// A wire that carries a value: each reading arrives as the argument of the log's action.
@TLAModel
struct MeteredLog {
    @TLAModel(effects: MeterOut.self)
    struct Meter {
        fileprivate(set) var ticks = 0

        @Action mutating func tick() throws {
            try require(ticks < 2)
            ticks += 1
            effects.reading(value: ticks)
        }
    }

    @TLAModel
    struct Log {
        fileprivate(set) var last = 0
        fileprivate(set) var total = 0

        @Action mutating func record(@In(1...2) value: Int) {
            last = value
            total += value
        }
    }

    private(set) var meter = Meter()
    private(set) var log = Log()

    @Wiring var wires: Wires<Self> {
        Wire(\.meter, .reading, to: \.log, Log.Action.Delivery.record)
    }

    @Reachable var bothRecorded: Bool { log.last == 2 && log.total == 3 }
    @Invariant var inOrder: Bool { log.total != 2 }
}

@Effects enum BellOut: Hashable, Sendable { case ring }

/// A lamp that is already lit refuses a ring. Its wire drops the refused message instead of keeping it waiting.
@TLAModel
struct BellAndLamp {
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

    private(set) var bell = Bell()
    private(set) var lamp = Lamp()

    @Wiring var wires: Wires<Self> {
        Wire(\.bell, .ring, to: \.lamp, .light, unaccepted: .discard)
    }
}

@Effects enum TickerOut: Hashable, Sendable { case tick }

/// A member's own invariant is checked on every state of the system and reported under the member's role.
@TLAModel
struct TickCounting {
    @TLAModel(effects: TickerOut.self)
    struct Ticker {
        fileprivate(set) var ticks = 0

        @Action mutating func tick() throws {
            try require(ticks < 2)
            ticks += 1
            effects.tick()
        }
    }

    @TLAModel
    struct Counter {
        fileprivate(set) var count = 0

        @Action mutating func increment() throws {
            try require(count < 2)
            count += 1
        }

        @Invariant var belowTwo: Bool { count < 2 }
    }

    private(set) var ticker = Ticker()
    private(set) var counter = Counter()

    @Wiring var wires: Wires<Self> {
        Wire(\.ticker, .tick, to: \.counter, .increment)
    }
}

/// The source of a small system, for the reader's diagnostics. `members` and `wires` replace the defaults.
enum WiredSystemSourceFixture {
    static let phone = """
        @TLAModel(effects: PhoneOut.self)
        struct Phone {
            fileprivate(set) var waiting = false
            @Action mutating func tapPair() throws {
                try require(!waiting)
                waiting = true
                effects.pairRequest()
            }
            @Action mutating func paired() throws {
                try require(waiting)
                waiting = false
            }
        }
        """

    static let device = """
        @TLAModel(effects: DeviceOut.self)
        struct Device {
            fileprivate(set) var checking = false
            @Action mutating func pairRequested() throws {
                try require(!checking)
                checking = true
                effects.accepted()
            }
        }
        """

    static let logger = """
        @TLAModel
        struct Logger {
            fileprivate(set) var last = 0
            @Action mutating func record(@In(1...2) value: Int) { last = value }
        }
        """

    static let stored = """
        private(set) var phone = Phone()
        private(set) var device = Device()
        """

    static let wires = """
        Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
        Wire(\\.device, .accepted, to: \\.phone, .paired)
        """

    static func source(models: [String] = [phone, device], stored: String = stored, wires: String = wires,
                       extra: String = "") -> String {
        """
        import SwiftTLA
        import SwiftTLAMacros

        @Effects enum PhoneOut: Hashable, Sendable { case pairRequest }
        @Effects enum DeviceOut: Hashable, Sendable { case accepted }

        @TLAModel
        struct Linked {
            \(models.joined(separator: "\n"))

            \(stored)

            @Wiring var wires: Wires<Self> {
                \(wires)
            }

            \(extra)
        }
        """
    }
}
