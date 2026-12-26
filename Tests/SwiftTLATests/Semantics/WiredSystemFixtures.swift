@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros

/// The phone, device and server of the wiring proposal, as three members and their `@Outputs` methods.
/// `PairingByHand` writes the same system by hand as one model, so the two must reach the same states.
///
/// The three models are ordinary models declared in another file. The model names each one by its type. Its inputs
/// are the two actions `PairingByHand` takes from outside: the phone's `tapPair` and the server's `block`. Every output
/// reaches another member, so nothing leaves the model.
@TLAModel
struct Pairing {
    @Owned private(set) var phone = Phone()
    @Owned private(set) var device = Device()
    @Owned private(set) var server = Server()

    @Action mutating func tapPair() throws {
        try phone.tapPair()
    }

    @Action mutating func block() {
        server.block()
    }

    @Outputs(of: \Self.phone)
    private mutating func phoneSaid(_ output: Phone.Output) throws {
        switch output {
        case .pairRequest: try device.pairRequested()
        }
    }

    @Outputs(of: \Self.device)
    private mutating func deviceSaid(_ output: Device.Output) throws {
        switch output {
        case .check: try server.check()
        case .accepted: try phone.paired()
        case .refused: try phone.rejected()
        }
    }

    @Outputs(of: \Self.server)
    private mutating func serverSaid(_ output: Server.Output) throws {
        switch output {
        case .allowed: try device.allowed()
        case .denied: try device.denied()
        }
    }

    @Invariant var pairedMeansBound: Bool { phone.state != .paired || device.state == .bound }

    @Temporal var requestIsAnswered: TemporalProperty { .leadsTo(phone.state == .waiting, phone.state != .waiting) }
}

/// An output that carries a value: each reading arrives in the `@Outputs` method, which records it in the log. The
/// queue holds two readings, so both may wait at once, in the order they were sent.
@TLAModel
struct MeteredLog {
    @Owned private(set) var meter = ReadingMeter()
    @Owned private(set) var log = ReadingLog()

    @Action mutating func tick() throws {
        try meter.tick()
    }

    @Outputs(of: \Self.meter)
    private mutating func meterSaid(_ output: ReadingMeter.Output) {
        switch output {
        case .reading(let value): log.record(value: value)
        }
    }

    @Reachable var bothRecorded: Bool { log.last == 2 && log.total == 3 }
    @Invariant var inOrder: Bool { log.total != 2 }
}

/// A member's own invariant is checked on every state of the model and reported under the member's role.
/// Its members are declared inside it: a nested model is a member like any other. Each tick waits at the linked
/// counter's door.
@TLAModel
struct TickCounting {
    @TLAModel
    struct Ticker {
        @Outputs enum Output: Hashable, Sendable { case tick }

        fileprivate(set) var ticks = 0

        @Action mutating func advance() throws {
            try #when(ticks < 2)
            ticks += 1
            outputs.tick()
        }
    }

    @TLAModel
    struct Counter {
        fileprivate(set) var count = 0

        @Action mutating func increment() throws {
            try #when(count < 2)
            count += 1
        }

        @Invariant var belowTwo: Bool { count < 2 }
    }

    @Owned private(set) var ticker = Ticker()
    @Linked var counter = Counter()

    @Action mutating func advance() throws {
        try ticker.advance()
    }

    @Outputs(of: \Self.ticker)
    private mutating func tickerSaid(_ output: Ticker.Output) throws {
        switch output {
        case .tick: try $counter.send(.increment)
        }
    }
}

/// A forwarding action and an own output give the model public names of its own: `start` and `done`.
@TLAModel
struct RenamedSplit {
    @Outputs enum Output: Hashable, Sendable { case done }

    @Owned private(set) var splitter = Splitter()
    @Owned private(set) var left = Echo()
    @Owned private(set) var right = Echo()

    @Action mutating func start() throws {
        try splitter.split()
    }

    @Outputs(of: \Self.splitter)
    private mutating func splitterSaid(_ output: Splitter.Output) {
        switch output {
        case .left: left.hear()
        case .right: right.hear()
        case .bothBack: outputs.done()
        }
    }

    @Outputs(of: \Self.left)
    private mutating func leftSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }

    @Outputs(of: \Self.right)
    private mutating func rightSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }
}

/// An output the model drops on purpose: the splitter's `bothBack` leaves no output and waits in no queue.
@TLAModel
struct QuietSplit {
    @Owned private(set) var splitter = Splitter()
    @Owned private(set) var left = Echo()
    @Owned private(set) var right = Echo()

    @Action mutating func split() throws {
        try splitter.split()
    }

    @Outputs(of: \Self.splitter)
    private mutating func splitterSaid(_ output: Splitter.Output) {
        switch output {
        case .left: left.hear()
        case .right: right.hear()
        case .bothBack: break
        }
    }

    @Outputs(of: \Self.left)
    private mutating func leftSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }

    @Outputs(of: \Self.right)
    private mutating func rightSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }
}

/// The source of a small model with members, for its diagnostics. `models`, `stored` and `body` replace the defaults.
enum WiredSystemSourceFixture {
    static let phone = """
        @TLAModel
        struct Phone {
            @Outputs enum Output: Hashable, Sendable { case pairRequest }
            fileprivate(set) var waiting = false
            @Action mutating func tapPair() throws {
                try #when(!waiting)
                waiting = true
                outputs.pairRequest()
            }
            @Action mutating func paired() throws {
                try #when(waiting)
                waiting = false
            }
        }
        """

    static let device = """
        @TLAModel
        struct Device {
            @Outputs enum Output: Hashable, Sendable { case accepted }
            fileprivate(set) var checking = false
            @Action mutating func pairRequested() throws {
                try #when(!checking)
                checking = true
                outputs.accepted()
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
        @Owned private(set) var phone = Phone()
        @Owned private(set) var device = Device()
        """

    /// The phone's input, and an `@Outputs` method for each member: the phone's request reaches the device, the
    /// device's answer the phone.
    static let tapPair = """
        @Action mutating func tapPair() throws { try phone.tapPair() }
        """

    static let phoneSaid = """
        @Outputs(of: \\Self.phone)
        private mutating func phoneSaid(_ output: Phone.Output) throws {
            switch output {
            case .pairRequest: try device.pairRequested()
            }
        }
        """

    static let deviceSaid = """
        @Outputs(of: \\Self.device)
        private mutating func deviceSaid(_ output: Device.Output) throws {
            switch output {
            case .accepted: try phone.paired()
            }
        }
        """

    static let body = [tapPair, phoneSaid, deviceSaid].joined(separator: "\n")

    /// The same with the device linked: the request waits at its door, its answer on the wire to `deviceSaid`.
    static func linkedStored(capacity: String? = nil) -> String {
        """
        @Owned private(set) var phone = Phone()
        @Linked\(capacity.map { "(capacity: " + $0 + ")" } ?? "") var device = Device()
        """
    }

    static let linkedBody = """
        @Action mutating func tapPair() throws { try phone.tapPair() }
        @Outputs(of: \\Self.phone)
        private mutating func phoneSaid(_ output: Phone.Output) throws {
            switch output {
            case .pairRequest: try $device.send(.pairRequested)
            }
        }
        @Outputs(of: \\Self.$device)
        private mutating func deviceSaid(_ output: Device.Output) throws {
            switch output {
            case .accepted: try phone.paired()
            }
        }
        """

    /// `models` are declared inside the model, `outside` beside it.
    static func source(models: [String] = [phone, device], outside: [String] = [], stored: String = stored,
                       body: String = body, extra: String = "") -> String {
        """
        import SwiftTLA
        import SwiftTLAMacros

        \(outside.joined(separator: "\n\n"))

        @TLAModel
        struct Linked {
            \(models.joined(separator: "\n"))

            \(stored)

            \(body)

            \(extra)
        }
        """
    }
}
