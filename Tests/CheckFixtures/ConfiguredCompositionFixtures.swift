import SwiftTLA
import SwiftTLAMacros

/// Two constructed services with different settings. The first call goes to the
/// second declaration, so exchanged doors or settings change both receipts.
@TLAModel
struct ConfiguredTwinWriter {
    let shallow: Int
    let deep: Int
    @Linked var near: BenchmarkProtocolJournal
    @Linked var far: BenchmarkProtocolJournal
    private(set) var farReceipt = 0
    private(set) var nearReceipt = 0

    init(shallow: Int, deep: Int) {
        self.shallow = shallow
        self.deep = deep
        near = BenchmarkProtocolJournal(depth: shallow)
        far = BenchmarkProtocolJournal(depth: deep)
    }

    @Process private mutating func write() async throws {
        farReceipt = try await far.append(symbol: 1)
        nearReceipt = try await near.append(symbol: 0)
    }

    @Invariant var receiptsMatch: Bool {
        (farReceipt == 0 || farReceipt == 3) && (nearReceipt == 0 || (nearReceipt == 2 && farReceipt == 3))
    }
    @Reachable var completed: Bool { nearReceipt == 2 }
}

/// Two copies of a configured process with its own service, one level down.
@TLAModel
struct ConfiguredNestedWriters {
    let depth: Int
    @Owned private(set) var left: ConfiguredLocalWriter
    @Owned private(set) var right: ConfiguredLocalWriter

    init(depth: Int) {
        self.depth = depth
        left = ConfiguredLocalWriter(depth: depth, symbol: 0)
        right = ConfiguredLocalWriter(depth: depth, symbol: 1)
    }

    @Invariant var settingsStayApart: Bool {
        left.depth == depth && right.depth == depth && left.symbol == 0 && right.symbol == 1
    }
    @Reachable var bothFinished: Bool { left.finished && right.finished && left.second == 5 && right.second == 6 }
}

/// The process, the handler and the claims all read the setting. The owned
/// member needs none, so its declaration gives its start.
@TLAModel
struct ConfiguredMeterProcess {
    let factor: Int
    @Linked(capacity: 2) var service: MeterService
    @Owned private(set) var lamp = CopiesLamp()
    private(set) var answer = 0
    private(set) var hits = 0

    init(factor: Int) {
        self.factor = factor
        service = MeterService(factor: factor)
    }

    @Process private mutating func read() async throws {
        let received = try await service.measure(sample: 2)
        answer = received + factor
    }

    @Outputs(of: \Self.$service)
    private mutating func measured(_ event: MeterService.Output) {
        switch event {
        case .measured(let value):
            if value == 2 * factor {
                hits += 1
                lamp.toggle()
            }
        }
    }

    @Outputs(of: \Self.lamp)
    private mutating func lampSaid(_ output: CopiesLamp.Output) {
        switch output {
        case .switched: break
        }
    }

    @Invariant var eventComesFirst: Bool { answer == 0 || (answer == 3 * factor && hits == 1 && lamp.on) }
    @Reachable var completed: Bool { answer == 3 * factor }
}

/// A configured process beside linked copies. The input that adds a copy is the
/// outer model's.
@TLAModel
struct ConfiguredLinkedCopies {
    let limit: Int
    @Owned private(set) var writer: ConfiguredLocalWriter
    @Linked var lamps: [MemberID<CopiesLamp>: CopiesLamp] = [:]
    private(set) var paired = 0

    init(limit: Int) {
        self.limit = limit
        writer = ConfiguredLocalWriter(depth: 2, symbol: 1)
    }

    @Action mutating func pair(_ id: MemberID<CopiesLamp>) throws {
        try #when(paired < limit && $lamps[id] == nil)
        $lamps.insert(CopiesLamp(), forKey: id)
        paired += 1
    }

    @Outputs(of: \Self.$lamps)
    private mutating func lampSaid(_ output: CopiesLamp.Output, from id: MemberID<CopiesLamp>) {
        switch output {
        case .switched: break
        }
    }

    @Invariant var withinLimit: Bool { paired <= limit && writer.symbol == 1 }
    @Reachable var allDone: Bool { paired == limit && writer.finished }
}
