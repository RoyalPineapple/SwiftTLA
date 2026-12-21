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

    @Test func aSharedServiceCountsItsInboxAndReplyOnlyOutboxOnce() throws {
        let model = try Self.read(Self.service + """

            @TLAModel struct TicketOwner {
                @Linked(capacity: 2) var service = TicketService()
                @Owned private(set) var first = TicketClient(service: \\Self.$service)
                @Owned private(set) var second = TicketClient(service: \\Self.$service)
                @Invariant var pendingBound: Bool { pendingDeliveries.count <= 4 }
                @Reachable var waiting: Bool { !self.pendingDeliveries.isEmpty }
                @Temporal var drained: TemporalProperty { .eventually(pendingDeliveries.isEmpty) }
            }
            """, model: "TicketOwner")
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

    @Test func ordinaryEventsAndDirectedReturnsShareOneObservedOutbox() throws {
        let model = try Self.read("""
            @Outputs enum MeterNotice: Hashable, Sendable { case measured(value: Int) }
            @TLAModel(outputs: MeterNotice.self) struct Meter {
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
                @Outputs(of: \\Self.$service) private mutating func notice(_ output: MeterNotice) {
                    switch output { case .measured(let value): events += value }
                }
                @Invariant var pendingBound: Bool { pendingDeliveries.count <= 2 }
            }
            """, model: "MeterOwner")
        let count = try Self.count(model)
        #expect(Self.queueLengths(count).count == 2)
        #expect(Self.queueNames(count, in: model) == ["$service.inbox", "$service.outbox"])
        let outbox = try #require(model.fields.first { $0.name.swift == "$service.outbox" })
        guard case .array(.enumeration(let delivery)) = outbox.type else { throw ShapeError.malformedClaim }
        #expect(delivery.cases.map(\.name) == ["measured", "_return_measure"])
        #expect(try model.exported().tla.contains("Len(service_outbox) + Len(service_inbox)"))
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
