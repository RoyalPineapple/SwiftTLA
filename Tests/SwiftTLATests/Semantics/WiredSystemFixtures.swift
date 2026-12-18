import SwiftTLA
import SwiftTLAMacros

/// The phone, device and server of the wiring proposal, as three models and six wires. `PairingByHand` writes the
/// same system by hand as one model, so the two must reach the same states.
///
/// The three models are ordinary models declared in another file. The system names each one by its type. Its outside
/// inputs are the two actions `PairingByHand` takes from outside: the phone's `tapPair` and the server's `block`. Every
/// effect is wired, so nothing leaves the system.
@TLAModel
struct Pairing {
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
        Passthrough(\.phone, .tapPair)
        Passthrough(\.server, .block)
    }

    @Invariant var pairedMeansBound: Bool { phone.state != .paired || device.state == .bound }

    @Temporal var requestIsAnswered: TemporalProperty { .leadsTo(phone.state == .waiting, phone.state != .waiting) }
}

/// A wire that carries a value: each reading arrives as the argument of the log's action. The wire holds two readings,
/// so both may wait at once, in the order they were sent.
@TLAModel
struct MeteredLog {
    private(set) var meter = ReadingMeter()
    private(set) var log = ReadingLog()

    @Wiring var wires: Wires<Self> {
        Wire(\.meter, .reading, to: \.log, ReadingLog.Action.Delivery.record, capacity: 2)
        Passthrough(\.meter, .tick)
    }

    @Reachable var bothRecorded: Bool { log.last == 2 && log.total == 3 }
    @Invariant var inOrder: Bool { log.total != 2 }
}

/// A lamp that is already lit refuses a ring. Its wire drops the refused message instead of keeping it waiting.
@TLAModel
struct BellAndLamp {
    private(set) var bell = Bell()
    private(set) var lamp = Lamp()

    @Wiring var wires: Wires<Self> {
        Wire(\.bell, .ring, to: \.lamp, .light, unaccepted: .discard)
        Passthrough(\.bell, .press)
    }
}

@Effects enum TickerOut: Hashable, Sendable { case tick }

/// A member's own invariant is checked on every state of the system and reported under the member's role.
/// Its members are declared inside it: a nested model is a member like any other. The ticker's action is not named
/// `tick` like its effect: `Passthrough(\.ticker, .tick)` would name both.
@TLAModel
struct TickCounting {
    @TLAModel(effects: TickerOut.self)
    struct Ticker {
        fileprivate(set) var ticks = 0

        @Action mutating func advance() throws {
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
        Passthrough(\.ticker, .advance)
    }
}

/// `as:` gives a passed-through action and a passed-through effect a public name of the system's own.
@TLAModel
struct RenamedSplit {
    private(set) var splitter = Splitter()
    private(set) var left = Echo()
    private(set) var right = Echo()

    @Wiring var wires: Wires<Self> {
        Wire(\.splitter, .left, to: \.left, .hear)
        Wire(\.splitter, .right, to: \.right, .hear)
        Wire(\.left, .back, to: \.splitter, .acknowledge, as: "leftBack")
        Wire(\.right, .back, to: \.splitter, .acknowledge, as: "rightBack")
        Passthrough(\.splitter, .split, as: "start")
        Passthrough(\.splitter, .bothBack, as: "done")
    }
}

/// An effect the system drops on purpose: the splitter's `bothBack` leaves no output.
@TLAModel
struct QuietSplit {
    private(set) var splitter = Splitter()
    private(set) var left = Echo()
    private(set) var right = Echo()

    @Wiring var wires: Wires<Self> {
        Wire(\.splitter, .left, to: \.left, .hear)
        Wire(\.splitter, .right, to: \.right, .hear)
        Wire(\.left, .back, to: \.splitter, .acknowledge, as: "leftBack")
        Wire(\.right, .back, to: \.splitter, .acknowledge, as: "rightBack")
        Passthrough(\.splitter, .split)
        Ignored(\.splitter, .bothBack)
    }
}

/// The source of a small system, for its diagnostics. `models`, `stored` and `wires` replace the defaults.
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
        Passthrough(\\.phone, .tapPair)
        """

    /// `models` are declared inside the system, `outside` beside it.
    static func source(models: [String] = [phone, device], outside: [String] = [], stored: String = stored,
                       wires: String = wires, extra: String = "") -> String {
        """
        import SwiftTLA
        import SwiftTLAMacros

        @Effects enum PhoneOut: Hashable, Sendable { case pairRequest }
        @Effects enum DeviceOut: Hashable, Sendable { case accepted }

        \(outside.joined(separator: "\n\n"))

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
