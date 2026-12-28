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

    @Test("An empty local queue cannot establish idleness with an independent process")
    func idleRequiresTurnEvidence() {
        let source = Self.service + """

            @TLAModel struct TicketOwner {
                @Linked var service = TicketService()
                @Owned private(set) var client = TicketClient(service: \\Self.$service)
                @Invariant var quiet: Bool { self.isIdle }
            }
            """
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift")
        #expect(result.diagnostics.contains { $0.message.contains("enabled process turns or nested queues") })
        #expect(!result.models.contains { $0.name.swift == "TicketOwner" })
    }

    private static func panel(_ extra: String) -> String {
        """
        @TLAModel struct Light {
            private(set) var lit = false
            @Action mutating func light() throws {
                try #when(!lit)
                lit = true
            }
        }
        @TLAModel struct Panel {
            @Linked var lamp = Light()
            private(set) var pressed = false
            @Action mutating func press() throws {
                try #when(!pressed)
                try $lamp.send(.light)
                pressed = true
            }
            \(extra)
        }
        """
    }

    @Test func aClaimSourceCanCallAnotherQueueGetter() throws {
        let owner = try Self.read(Self.panel("""
            private var waiting: Bool { pendingDeliveries.count > 0 }
            private var needsDelivery: Bool { waiting }
            @LeadsTo(from: \\Self.needsDelivery) var delivered: Bool { pressed }
            @Temporal var quiet: TemporalProperty { .eventually(isIdle) }
            """), model: "Panel")
        let exported = try owner.exported()
        #expect(exported.tla.contains("Len(lamp_inbox)"))
        #expect(exported.tla.contains("~>"))
        #expect(exported.configuration.contains("PROPERTY delivered"))
    }

    @Test(arguments: [
        "try #when(ready()); changed = true",
        "changed = ready()"
    ])
    func aClaimHelperCannotFeedAnActionOrItsGuard(_ body: String) {
        let source = Self.panel("""
            private(set) var changed = false
            private var empty: Bool { pendingDeliveries.isEmpty }
            private func ready() -> Bool { empty }
            @Invariant var quiet: Bool { ready() }
            @Action mutating func inspect() throws { \(body) }
            """)
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift")
        #expect(result.diagnostics.contains { $0.message.contains("The action 'inspect' reads pendingDeliveries or isIdle") })
        #expect(!result.models.contains { $0.name.swift == "Panel" })
    }

    @Test(arguments: ["pendingDeliveries.count > 0", "isIdle"])
    func aDeliveryObservationCannotGuardAnAction(_ observation: String) {
        let source = Self.panel("""
            @Action mutating func guarded() throws {
                try #when(\(observation))
                try $lamp.send(.light)
            }
            """)
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift")
        let name = observation == "isIdle" ? "isIdle" : "pendingDeliveries"
        #expect(result.diagnostics.contains { $0.message.contains(name) })
        #expect(!result.models.contains { $0.name.swift == "Panel" })
    }

    @Test func aGetterCannotEnableAnUnsupportedQueueOperation() {
        let source = Self.panel("""
            private var invalid: Bool { pendingDeliveries.first != nil }
            @Invariant var unsupported: Bool { invalid }
            """)
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift")
        #expect(result.diagnostics.contains { $0.message.contains("Read `pendingDeliveries.count`") })
        #expect(!result.models.contains { $0.name.swift == "Panel" })
    }

    @Test func aGetterCannotEstablishIdlenessWithoutProcessEvidence() {
        let source = Self.service + """

            @TLAModel struct TicketOwner {
                @Linked var service = TicketService()
                @Owned private(set) var client = TicketClient(service: \\Self.$service)
                private var noWork: Bool { self.isIdle }
                @Invariant var quiet: Bool { noWork }
            }
            """
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift")
        #expect(result.diagnostics.contains { $0.message.contains("enabled process turns or nested queues") })
        #expect(!result.models.contains { $0.name.swift == "TicketOwner" })
    }

    @Test("A waiting request is nonidle even if refused by the receiver")
    func idleUsesThePhysicalInbox() throws {
        let owner = try Self.read("""
            @TLAModel struct Light {
                private(set) var lit = false
                @Action mutating func light() throws {
                    try #when(!lit)
                    lit = true
                }
            }
            @TLAModel struct Panel {
                @Linked var lamp = Light()
                @Action mutating func press() throws { try $lamp.send(.light) }
                @Reachable var waiting: Bool { !self.isIdle }
            }
            """, model: "Panel")
        let text = try owner.exported().tla
        #expect(text.contains("Len(lamp_inbox) = 0"))
    }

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
                @Invariant var replies: Bool { self.pendingDeliveries.filter { item in item == .serviceOutput }.count <= 2 }
                @Reachable var requestThenReply: Bool { pendingDeliveries == [.sentTo_service, .serviceOutput] }
                @Reachable var replyThenRequest: Bool { pendingDeliveries == [.serviceOutput, .sentTo_service] }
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
                @Invariant var outputsOnly: Bool { pendingDeliveries.filter { $0 == .serviceOutput }.count <= 2 }
                @Reachable var twoOutputs: Bool { pendingDeliveries == [.serviceOutput, .serviceOutput] }
                @Reachable var oneRequest: Bool { self.pendingDeliveries == [.sentTo_service] }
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

    @Test func oneCaseCountsOneResolvedQueueAndLiteralOrderFollowsTheLayout() throws {
        let tickets = try Self.tickets(bound: 2)
        let meter = try Self.meter(bound: 2)
        let replies = try Self.count(tickets, claim: "replies")
        let outputs = try Self.count(meter, claim: "outputsOnly")
        #expect(Self.queueNames(replies, in: tickets) == ["$service.outbox"])
        #expect(Self.queueNames(outputs, in: meter) == ["$service.outbox"])
        // Without an ordinary handler the reply-only wire follows the inbox.
        let ordered = try #require(tickets.claims.first { $0.name.swift == "requestThenReply" })
        let reversed = try #require(tickets.claims.first { $0.name.swift == "replyThenRequest" })
        #expect(Self.queueNames(ordered.condition, in: tickets) == ["$service.inbox", "$service.outbox"])
        guard case .bool(false) = reversed.condition.kind else { throw ShapeError.malformedClaim }

        // Two adjacent copies of the output case still require every other queue to be empty.
        let repeated = try #require(meter.claims.first { $0.name.swift == "twoOutputs" })
        let request = try #require(meter.claims.first { $0.name.swift == "oneRequest" })
        for (claim, lengths) in [(repeated, [2, 0]), (request, [0, 1])] {
            guard case .apply(.and, let terms) = claim.condition.kind, terms.count == 2 else {
                throw ShapeError.malformedClaim
            }
            for (term, (queue, length)) in zip(terms, zip(["$service.outbox", "$service.inbox"], lengths)) {
                guard case .apply(.equal, let pair) = term.kind, pair.count == 2,
                      case .apply(.arrayCount, _) = pair[0].kind, case .int(let expected) = pair[1].kind else {
                    throw ShapeError.malformedClaim
                }
                #expect(Self.queueNames(pair[0], in: meter) == [queue])
                #expect(expected == length)
            }
        }
        let text = try meter.exported().tla
        #expect(text.contains("Len(service_outbox) = 2"))
        #expect(text.contains("Len(service_inbox) = 0"))
    }

    @Test func anAuthoredLocalWinsOverTheClaimObservation() throws {
        let model = try Self.read(Self.service + """
            @TLAModel struct TicketOwner {
                @Linked var service = TicketService()
                @Owned private(set) var client = TicketClient(service: \\Self.$service)
                @Invariant var localSequence: Bool {
                    let pendingDeliveries = [1, 2]
                    return pendingDeliveries == [1, 2]
                }
            }
            """, model: "TicketOwner")
        let local = try #require(model.claims.first { $0.name.swift == "localSequence" })
        #expect(Self.queueNames(local.condition, in: model).isEmpty)
    }

    @Test(arguments: [
        "pendingDeliveries.filter { $0 == .serviceInput }.count == 0",
        "pendingDeliveries.filter { $0 != .serviceOutput }.count == 0",
        "pendingDeliveries.filter { value in other == .serviceOutput }.count == 0",
        "pendingDeliveries.filter { [saved] value in value == .serviceOutput }.count == 0",
        "pendingDeliveries == [.sentTo_service, .otherOutput]",
        "pendingDeliveries == [.serviceOutput, .sentTo_service, .badCase]",
        "pendingDeliveries == [Delivery.serviceOutput]",
    ])
    func invalidCasesAndUnboundPredicatesAreRefused(_ expression: String) {
        let source = Self.service + """
            @TLAModel struct TicketOwner {
                @Linked var service = TicketService()
                @Owned private(set) var client = TicketClient(service: \\Self.$service)
                @Invariant var bad: Bool { \(expression) }
            }
            """
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift")
        #expect(!result.diagnostics.isEmpty)
        #expect(!result.models.contains { $0.name.swift == "TicketOwner" })
    }

    @Test func aCopyDeliveryCannotBeReadAsAnUnaddressedCase() throws {
        let source = """
            @TLAModel struct Worker {
                private(set) var runs = 0
                @Action mutating func run() { runs += 1 }
            }
            @TLAModel struct Owner {
                @Linked var workers: [MemberID<Worker>: Worker] = [:]
                @Action mutating func start(_ id: MemberID<Worker>) throws {
                    try #when($workers[id] == nil)
                    $workers.insert(Worker(), forKey: id)
                    try $workers[id]?.send(.run)
                }
                @Invariant var unsupported: Bool { pendingDeliveries == [.sentTo_workers] }
            }
            """
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift", copies: ["workers": 2])
        #expect(result.diagnostics.contains {
            $0.message == "A delivery case for a linked copy carries an id. Read "
                + "`pendingDeliveries.count` across copies."
        })
        #expect(!result.models.contains { $0.name.swift == "Owner" })
    }

    @Test func collidingInputAndOutputTagsNeverSelectTheFirstQueue() {
        let source = """
            @TLAModel struct Chime {
                @Outputs enum Output: Hashable, Sendable { case rang }
                @Action mutating func ring() { outputs.rang() }
            }
            @TLAModel struct Lamp {
                private(set) var lit = false
                @Action mutating func light() { lit = true }
            }
            @TLAModel struct Room {
                @Linked var sentTo_chime = Chime()
                @Linked var chimeOutput = Lamp()
                @Action mutating func ring() throws { try $sentTo_chime.send(.ring) }
                @Outputs(of: \\Self.$sentTo_chime) private mutating func heard(_ event: Chime.Output) throws {
                    switch event { case .rang: try $chimeOutput.send(.light) }
                }
                @Invariant var ambiguous: Bool { pendingDeliveries.filter { $0 == .sentTo_chimeOutput }.count <= 1 }
            }
            """
        let result = Gate.check(source: source, file: "PendingDeliveryCount.swift")
        #expect(result.diagnostics.contains { $0.message.contains("must name exactly one") })
        #expect(!result.models.contains { $0.name.swift == "Room" })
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
                @Reachable var waiting: Bool {
                    pendingDeliveries.contains { delivery in
                        switch delivery {
                        case .sentTo_workers(let id): return $workers[id] != nil
                        }
                    }
                }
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
        let waiting = try #require(model.claims.first { $0.name.swift == "waiting" })
        guard case .quantified(.containsWhere, let copy, let domain, let test) = waiting.condition.kind,
              case .apply(.and, let terms) = test.kind, terms.count == 2,
              case .apply(.intLess, let comparison) = terms[0].kind, comparison.count == 2,
              case .int(0) = comparison[0].kind,
              case .apply(.arrayCount, let pending) = comparison[1].kind, pending.count == 1,
              case .apply(.dictValue, let queues) = pending[0].kind, queues.count == 2,
              case .local(let recipient) = queues[1].kind,
              case .binding(_, let tag, _) = terms[1].kind,
              case .enumCase(_, let payload) = tag.kind, payload.count == 1,
              case .local(let address) = payload[0].kind else { throw ShapeError.malformedClaim }
        #expect(copy == recipient && recipient == address)
        #expect(Self.queueNames(domain, in: model) == ["$workers.inbox"])
        #expect(Self.queueNames(test, in: model) == ["$workers.inbox", "$workers"])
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
