import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Pending deliveries observe the owner's physical queues. In particular,
/// multiple injected callers do not get private copies of a service's queues.
struct PendingDeliveryCountTests {
    enum ShapeError: Error { case malformedClaim }

    private static let service = """
        @TLAModel struct TicketService {
            private(set) var supplied = false
            @Action mutating func reserve() -> Bool {
                let accepted = !supplied
                supplied = true
                return accepted
            }
        }
        @TLAModel struct TicketClient {
            @Linked var service: TicketService
            private(set) var accepted = false
            @Process private mutating func request() async throws {
                accepted = try await service.reserve()
            }
        }
        """

    private static func read(_ source: String, model name: String) throws -> Model {
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift", copies: ["workers": 2])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == name })
    }

    private static func count(_ model: Model, claim name: String = "pendingBound") throws -> Expr {
        let claim = try #require(model.claims.first { $0.name.swift == name })
        guard case .apply(.intLessOrEqual, let operands) = claim.condition.kind, operands.count == 2 else {
            throw ShapeError.malformedClaim
        }
        return operands[0]
    }

    private static func queueLengths(_ expression: Expr) -> [Expr] {
        if case .apply(.intAdd, let operands) = expression.kind { return operands.flatMap(queueLengths) }
        return [expression]
    }

    private static func queueNames(_ expression: Expr, in model: Model) -> Set<String> {
        Set(expression.readFields.map { model.fields[$0].name.swift })
    }

    static func tickets(bound: Int) throws -> Model {
        try read(service + """

            @TLAModel struct TicketOwner {
                @Linked(capacity: 2) var service = TicketService()
                @Owned private(set) var first = TicketClient(service: \\Self.$service)
                @Owned private(set) var second = TicketClient(service: \\Self.$service)
                @Invariant var pendingBound: Bool { pendingDeliveries.count <= \(bound) }
                @Reachable var waiting: Bool { !self.pendingDeliveries.isEmpty }
                @Temporal var drained: TemporalProperty { .eventually(pendingDeliveries.isEmpty) }
            }
            """, model: "TicketOwner")
    }

    @Test func aSharedServiceCountsItsInboxAndReplyOnlyOutboxOnce() throws {
        let model = try Self.tickets(bound: 2)
        let count = try Self.count(model)
        let expected: Set<String> = ["$service.inbox", "$service.outbox"]
        let terms = Self.queueLengths(count)
        #expect(terms.count == 2)
        #expect(terms.allSatisfy { term in
            if case .apply(.arrayCount, _) = term.kind { return true }
            return false
        })
        #expect(Self.queueNames(count, in: model) == expected)
        let waiting = try #require(model.claims.first { $0.name.swift == "waiting" })
        #expect(Self.queueNames(waiting.condition, in: model) == expected)
        let drained = try #require(model.temporals.first { $0.name.swift == "drained" })
        let eventual = try #require(drained.shape.conditions.first)
        #expect(Self.queueNames(eventual, in: model) == expected)
        let exported = try model.exported()
        #expect(exported.tla.contains("Len(service_inbox) + Len(service_outbox)"))
        #expect(exported.configuration.contains("PROPERTY drained"))
    }

    static func meter(bound: Int) throws -> Model {
        try read("""
            @TLAModel struct Meter {
                @Outputs enum Output: Hashable, Sendable { case measured(value: Int) }

                @Action mutating func measure() -> Int {
                    outputs.measured(value: 2)
                    return 2
                }
            }
            @TLAModel struct Reader {
                @Linked var meter: Meter
                private(set) var last = 0
                @Process private mutating func read() async throws {
                    last = try await meter.measure()
                }
            }
            @TLAModel struct MeterOwner {
                @Linked(capacity: 2) var service = Meter()
                @Owned private(set) var reader = Reader(meter: \\Self.$service)
                private(set) var events = 0
                @Outputs(of: \\Self.$service) private mutating func notice(_ output: Meter.Output) {
                    switch output { case .measured(let value): events += value }
                }
                @Invariant var pendingBound: Bool { pendingDeliveries.count <= \(bound) }
            }
            """, model: "MeterOwner")
    }

    @Test func ordinaryEventsAndDirectedReturnsShareOneObservedOutbox() throws {
        let model = try Self.meter(bound: 2)
        let count = try Self.count(model)
        #expect(Self.queueLengths(count).count == 2)
        #expect(Self.queueNames(count, in: model) == ["$service.inbox", "$service.outbox"])
        let outbox = try #require(model.fields.first { $0.name.swift == "$service.outbox" })
        guard case .array(.enumeration(let delivery)) = outbox.type else { throw ShapeError.malformedClaim }
        #expect(delivery.cases.map(\.name) == ["measured", "_return_measure"])
        #expect(try model.exported().tla.contains("Len(service_outbox) + Len(service_inbox)"))
    }

    @Test func unusedReturnDoesNotCreateReplyTransport() throws {
        let model = try Self.read("""
            @TLAModel struct Service {
                private(set) var value = 0
                @Action mutating func tick() { value = 1 - value }
                @Action mutating func fetch() -> Int { return value }
            }
            @TLAModel struct Root {
                @Linked var meter = Service()
                @Action mutating func tick() throws { try $meter.send(.tick) }
                @Invariant var pendingBound: Bool { pendingDeliveries.count <= 1 }
            }
            """, model: "Root")
        let count = try Self.count(model)
        #expect(Self.queueNames(count, in: model) == ["$meter.inbox"])
        guard case .apply(.arrayCount, _) = count.kind else { throw ShapeError.malformedClaim }
        #expect(!model.fields.contains { $0.name.swift == "$meter.outbox" })
        #expect(!model.actions.contains { $0.name.swift == "$meter.outputs" })
        let exported = try model.exported()
        #expect(exported.tla.contains("pendingBound == Len(meter_inbox) <= 1"))
        #expect(exported.tla.contains("WF_vars(meter_receive)"))
        #expect(!exported.tla.contains("meter_outbox"))
        #expect(!exported.tla.contains("meter_outputs"))
        #expect(!exported.tla.contains("_return_fetch"))
        #expect(!exported.configuration.contains("meter_outputs"))
    }

    @Test func copyQueuesCountLiveKeysAndExcludeDescendantWires() throws {
        let model = try Self.read("""
            @TLAModel struct Worker {
                private(set) var turns = 0
                @Action mutating func turn() { turns += 1 }
            }
            @TLAModel struct Nested {
                @Linked var member = Worker()
                @Action mutating func send() throws { try $member.send(.turn) }
            }
            @TLAModel struct Owner {
                @Owned private(set) var child = Nested()
                @Linked var workers: [MemberID<Worker>: Worker] = [:]
                @Action mutating func schedule(_ id: MemberID<Worker>) throws {
                    try #when($workers[id] == nil)
                    $workers.insert(Worker(), forKey: id)
                    try $workers[id]?.send(.turn)
                }
                @Invariant var pendingBound: Bool { self.pendingDeliveries.count <= 2 }
            }
            """, model: "Owner")
        let count = try Self.count(model)
        #expect(Self.queueNames(count, in: model) == ["$workers.inbox"])
        guard case .apply(.mapSum, let operands) = count.kind, operands.count == 2,
              case .dictionaryFrom(let id, let keys, let length) = operands[0].kind,
              case .apply(.dictKeys, _) = keys.kind,
              case .apply(.arrayCount, let lists) = length.kind, lists.count == 1,
              case .apply(.dictValue, let indexed) = lists[0].kind, indexed.count == 2,
              case .local(let selected) = indexed[1].kind else { throw ShapeError.malformedClaim }
        #expect(id == selected)
        #expect(keys == operands[1])
        #expect(try model.exported().tla.contains("SwiftMapSum"))
    }

    @Test(arguments: ["pendingDeliveries.first == nil", "pendingDeliveries == []", "pendingDeliveries.count(where: { _ in true }) == 0"])
    func unsupportedQueueValuesRemainPrivate(_ expression: String) throws {
        let source = Self.service + """

            @TLAModel struct TicketOwner {
                @Linked var service = TicketService()
                @Owned private(set) var client = TicketClient(service: \\Self.$service)
                @Invariant var unsupported: Bool { \(expression) }
            }
            """
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift")
        #expect(result.diagnostics.contains { $0.message.contains("pendingDeliveries.count") && $0.message.contains("pendingDeliveries.isEmpty") })
        #expect(!result.models.contains { $0.name.swift == "TicketOwner" })
    }

    @Test func actionsCannotObservePendingDeliveries() throws {
        let source = Self.service + """

            @TLAModel struct TicketOwner {
                @Linked var service = TicketService()
                @Owned private(set) var client = TicketClient(service: \\Self.$service)
                private(set) var count = 0
                @Action mutating func observe() { count = pendingDeliveries.count }
            }
            """
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift")
        #expect(result.diagnostics.contains { $0.message.contains("in a claim of a model with its own wires") })
        #expect(!result.models.contains { $0.name.swift == "TicketOwner" })
    }
}

extension CheckedOutputTLCTests {
    enum PendingScenario: String, CaseIterable, Sendable {
        case tickets, meter

        func model(bound: Int) throws -> Model {
            switch self {
            case .tickets: try PendingDeliveryCountTests.tickets(bound: bound)
            case .meter: try PendingDeliveryCountTests.meter(bound: bound)
            }
        }

        var request: String { self == .tickets ? "reserve" : "measure" }
        var replies: [String] { self == .tickets ? ["_return_reserve"] : ["measured", "_return_measure"] }

        // The two clients can leave one request each in either queue. The meter's
        // one request is exchanged atomically for an event followed by its reply.
        var occupancies: Set<QueueOccupancy> {
            switch self {
            case .tickets: [
                .init(inbox: 0, outbox: 0), .init(inbox: 1, outbox: 0), .init(inbox: 0, outbox: 1),
                .init(inbox: 2, outbox: 0), .init(inbox: 1, outbox: 1), .init(inbox: 0, outbox: 2)
            ]
            case .meter: [
                .init(inbox: 0, outbox: 0), .init(inbox: 1, outbox: 0), .init(inbox: 0, outbox: 2),
                .init(inbox: 0, outbox: 1)
            ]
            }
        }
    }

    struct QueueOccupancy: Hashable {
        let inbox: Int
        let outbox: Int
    }

    private static func occurrences(of tags: [String], in value: String) -> Int {
        // These fixtures have no recursively nested messages. Count the tag of each
        // actual envelope in TLC's sequence, without using the compiled predicate.
        let compact = value.filter { !$0.isWhitespace }
        return tags.reduce(0) { count, tag in
            count + compact.components(separatedBy: "[\(tag)|->").count - 1
        }
    }

    @Test(arguments: PendingScenario.allCases)
    func thePendingBoundCountsActualMessagesInBothQueues(_ scenario: PendingScenario) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try scenario.model(bound: 2)
        let (status, log, path) = try runTLC(model, in: directory)
        try #require(status == 0, "\(log)")
        let events = try Data(contentsOf: path).split(separator: 10).map { try JSONDecoder().decode(Event.self, from: Data($0)) }
        let states = events.compactMap { $0.state ?? $0.target }
        var actual: Set<QueueOccupancy> = []
        for state in states {
            let inbox = try #require(state.bindings.first { $0.name == "service_inbox" }?.tla)
            let outbox = try #require(state.bindings.first { $0.name == "service_outbox" }?.tla)
            actual.insert(.init(inbox: Self.occurrences(of: [scenario.request], in: inbox),
                                outbox: Self.occurrences(of: scenario.replies, in: outbox)))
        }
        #expect(actual == scenario.occupancies)
    }

    @Test(arguments: PendingScenario.allCases)
    func aBoundOfOneFailsAtTheFirstTwoPendingMessages(_ scenario: PendingScenario) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try scenario.model(bound: 1)
        let (status, log, _) = try runTLC(model, in: directory)
        try #require(status != 0 && log.contains("Invariant pendingBound is violated"), "\(log)")
        // Start, first send, then either the second send or the meter's service turn.
        let last = try #require(log.range(of: "State 3:"), "\(log)")
        let witness = String(log[last.upperBound...])
        #expect(!witness.contains("State 4:"))
        switch scenario {
        case .tickets:
            #expect(Self.occurrences(of: ["reserve"], in: witness) == 2)
        case .meter:
            #expect(Self.occurrences(of: ["measured"], in: witness) == 1)
            #expect(Self.occurrences(of: ["_return_measure"], in: witness) == 1)
        }
    }
}
