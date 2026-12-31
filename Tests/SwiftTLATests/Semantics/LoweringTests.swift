@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting
import SwiftTLAExport
import Testing
@testable import UpstreamParity

/// Packet 7, Lowering.tla. Check Wanted at every physical source in the
/// production graph. The labels come from the operation, never from a delta
/// inferred by comparing the two endpoints.
struct LoweringTests {
    private struct Answer: Hashable {
        let ticket: Int
        let granted: Int
    }

    private struct Desk: Hashable {
        var stock = 1
        var requests: [Int] = []
        var replies: [Answer] = []

        init() {}

        init(_ value: StockDriver, capacity: Int) throws {
            try #require(value.inbox.capacity == capacity && value.outbox.capacity == 1)
            stock = value.receiver.stock
            for request in value.inbox.pending {
                guard case .take = request.input else {
                    Issue.record("Unexpected command")
                    continue
                }
                requests.append(try #require(request.ticket))
            }
            for publication in value.outbox.pending {
                guard case .reply(let ticket, .take(let granted)) = publication else {
                    Issue.record("The quiet operation published an event")
                    continue
                }
                replies.append(Answer(ticket: ticket, granted: granted))
            }
        }
    }

    private struct Row: Hashable {
        var clients: [Int]
        var desks: [Desk]

        // SendSpec, ServeSpec and DrainSpec. Neither aliasing nor available
        // reply room is inferred from which moves happened to succeed.
        func wanted(shared: Bool, capacity: Int) -> [Int: Row] {
            var result: [Int: Row] = [:]
            for i in clients.indices where clients[i] == 0 {
                let k = shared ? 0 : i
                if desks[k].requests.count < capacity {
                    var next = self
                    next.clients[i] = 1
                    next.desks[k].requests.append(i + 1)
                    result[i + 1] = next
                }
            }
            for (k, desk) in desks.enumerated() {
                if let head = desk.requests.first, desk.replies.isEmpty {
                    var next = self
                    next.desks[k].stock = 0
                    next.desks[k].requests.removeFirst()
                    next.desks[k].replies = [Answer(ticket: head, granted: desk.stock)]
                    result[k + 3] = next
                }
                if let head = desk.replies.first {
                    var next = self
                    next.desks[k].replies.removeFirst()
                    next.clients[head.ticket - 1] = 2 + head.granted
                    result[k + 5] = next
                }
            }
            return result
        }
    }

    @discardableResult
    private func compare<Spec: SystemSpecification>(
        _ machine: SystemSnapshot<Spec>.Type, configuration: Spec.Configuration,
        shared: Bool, capacity: Int, completion: SystemSnapshot<Spec>.Property?,
        labels: [SystemSnapshot<Spec>.Action: Int],
        read: (SystemSnapshot<Spec>) throws -> Row
    ) throws -> [Row: [Int: Row]] where SystemSnapshot<Spec>.Property: CaseIterable {
        typealias M = SystemSnapshot<Spec>
        let report = try CheckRequest<M>("Lowering", checking: Set(M.Property.allCases), deadlock: nil,
            starts: { _ in try M.initialMachines(configuration: configuration) }).checkReport(maximumStates: 100)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return [:]
        }
        if let completion {
            try #require(report.propertyResults[completion]?.observed == .satisfied)
        }
        let count = shared ? (capacity == 1 ? 15 : 17) : 16
        try #require(graph.states.count == count)
        let moves = shared ? (capacity == 1 ? 16 : 20) : 24
        #expect(graph.edgeCount == moves)
        try #require(graph.initialStates.count == 1)
        let initial = try #require(graph.initialStates.first)
        let expected = Row(clients: [0, 0], desks: Array(repeating: Desk(), count: shared ? 1 : 2))
        #expect(try read(initial) == expected)
        var rows: [Row: [Int: Row]] = [:]
        var finals = Set<[Int]>()
        let transitions = graph.transitions
        for source in graph.states {
            let from = try read(source)
            try #require(from.desks.flatMap(\.replies).allSatisfy { (1...2).contains($0.ticket) })
            let wanted = from.wanted(shared: shared, capacity: capacity)
            var seen: [Int: Row] = [:]
            for edge in transitions[source] ?? [] {
                let symbol = try #require(labels[edge.action])
                let target = try read(edge.target)
                #expect(seen.updateValue(target, forKey: symbol) == nil)
            }
            #expect(rows.updateValue(seen, forKey: from) == nil)
            #expect(seen == wanted, "at \(from)")
            #expect(seen.isEmpty == from.clients.allSatisfy { $0 >= 2 })
            if seen.isEmpty { finals.insert(from.clients) }
        }
        #expect(rows.count == count)
        let outcomes: Set<[Int]> = shared ? [[2, 3], [3, 2]] : [[3, 3]]
        #expect(finals == outcomes)
        return rows
    }

    /// Read the actual committed Driver FIFOs. A shared recipient has one
    /// pair of wires even when the owner supplied it to two different ports.
    private func linkedRows<Spec: SystemSpecification>(
        _ machine: SystemSnapshot<Spec>.Type, capacity: Int, shared: Bool,
        first: Spec.Action, second: Spec.Action, completion: Spec.Property, mail: (Spec.Model) -> StockMail
    ) throws -> [Row: [Int: Row]] where Spec.Configuration == EmptyModelConfiguration, Spec.Property: CaseIterable {
        let members = Spec.members
        let desks = members.indices.filter { members[$0].isLinked }
        try #require(desks.count == (shared ? 1 : 2))
        let wires = Spec.wires
        var labels = [first: 1, second: 2]
        for wire in wires {
            let slot = try #require(desks.firstIndex(of: wire.linkedMember))
            labels[wire.delivery] = (wire.carried == nil ? 5 : 3) + slot
        }
        try #require(labels.count == 2 + 2 * desks.count)
        return try compare(machine, configuration: .init(), shared: shared, capacity: capacity,
                           completion: completion, labels: labels) { source in
            let clients = try mail(source._systemModelForStep())
            let snapshot = source.snapshot
            let parts = snapshot.members
            var values = try desks.map { index in
                var desk = Desk()
                desk.stock = try #require(parts[index].base as? TicketStock).stock
                return desk
            }
            let queues = snapshot.physicalQueues
            try #require(queues.count == wires.count)
            for (wire, queue) in zip(wires, queues) {
                let slot = try #require(desks.firstIndex(of: wire.linkedMember))
                if wire.carried != nil {
                    let inbox = try #require(queue as? Mailbox<Driver<TicketStock>.Request>)
                    #expect(inbox.capacity == capacity)
                    for request in inbox.pending {
                        #expect(request.ticket == nil)
                        switch request.input {
                        case .take(let ticket): values[slot].requests.append(ticket)
                        }
                    }
                } else {
                    let outbox = try #require(queue as? Mailbox<Driver<TicketStock>.Publication>)
                    #expect(outbox.capacity == 1)
                    for publication in outbox.pending {
                        guard case .event(.answered(let ticket, let granted)) = publication else {
                            Issue.record("Expected an answer event")
                            continue
                        }
                        values[slot].replies.append(Answer(ticket: ticket, granted: granted))
                    }
                }
            }
            return Row(clients: [clients.first, clients.second], desks: values)
        }
    }

    @Test(arguments: [1, 2])
    func onePhysicalFIFO(_ capacity: Int) throws {
        let manual = try compare(_CheckedSubject<SharedClients>.self, configuration: .init(capacity: capacity),
            shared: true, capacity: capacity, completion: .completed, labels: [
                ._inside_self(.postFirst): 1, ._inside_self(.postSecond): 2, ._inside_system(._inside_desk(._inside_self(.deliver))): 3, ._inside_self(.accept): 5
            ]) { machine in
                let model = try machine._systemModelForStep()
                return Row(clients: [model.system.first, model.system.second], desks: [try Desk(model.system.desk, capacity: capacity)])
            }
        let linked: [Row: [Int: Row]]
        if capacity == 1 {
            linked = try linkedRows(_CheckedSubject<OneOutlet1>.self, capacity: capacity, shared: true,
                first: ._inside_self(.postFirst), second: ._inside_self(.postSecond), completion: .completed) { $0.mail }
        } else {
            linked = try linkedRows(_CheckedSubject<OneOutlet2>.self, capacity: capacity, shared: true,
                first: ._inside_self(.postFirst), second: ._inside_self(.postSecond), completion: .completed) { $0.mail }
        }
        #expect(linked == manual)
    }

    @Test(arguments: [1, 2])
    func twoIndependentFIFOs(_ capacity: Int) throws {
        let manual = try compare(_CheckedSubject<SeparateClients>.self, configuration: .init(capacity: capacity),
            shared: false, capacity: capacity, completion: .completed, labels: [
                ._inside_self(.postFirst): 1, ._inside_self(.postSecond): 2, ._inside_system(._inside_left(._inside_self(.deliver))): 3,
                ._inside_system(._inside_right(._inside_self(.deliver))): 4, ._inside_self(.acceptLeft): 5, ._inside_self(.acceptRight): 6
            ]) { machine in
                let model = try machine._systemModelForStep()
                return Row(clients: [model.system.first, model.system.second],
                    desks: try [model.system.left, model.system.right].map { try Desk($0, capacity: capacity) })
            }
        let linked: [Row: [Int: Row]]
        if capacity == 1 {
            linked = try linkedRows(_CheckedSubject<TwoOutlets1>.self, capacity: capacity, shared: false,
                first: ._inside_self(.postFirst), second: ._inside_self(.postSecond), completion: .completed) { $0.mail }
        } else {
            linked = try linkedRows(_CheckedSubject<TwoOutlets2>.self, capacity: capacity, shared: false,
                first: ._inside_self(.postFirst), second: ._inside_self(.postSecond), completion: .completed) { $0.mail }
        }
        #expect(linked == manual)
    }

    @Test(arguments: [1, 2])
    func externalSharedRequests(_ capacity: Int) throws {
        try compare(_CheckedSubject<SharedDesk>.self, configuration: .init(capacity: capacity),
            shared: true, capacity: capacity, completion: nil, labels: [
                .postFirst: 1, .postSecond: 2, ._inside_desk(._inside_self(.deliver)): 3, .accept: 5
            ]) { machine in
                let model = try machine._systemModelForStep()
                return Row(clients: [model.first, model.second], desks: [try Desk(model.desk, capacity: capacity)])
            }
    }

    @Test(arguments: [1, 2])
    func externalSeparateRequests(_ capacity: Int) throws {
        try compare(_CheckedSubject<SeparateDesks>.self, configuration: .init(capacity: capacity),
            shared: false, capacity: capacity, completion: nil, labels: [
                .postFirst: 1, .postSecond: 2, ._inside_left(._inside_self(.deliver)): 3,
                ._inside_right(._inside_self(.deliver)): 4, .acceptLeft: 5, .acceptRight: 6
            ]) { machine in
                let model = try machine._systemModelForStep()
                return Row(clients: [model.first, model.second],
                    desks: try [model.left, model.right].map { try Desk($0, capacity: capacity) })
            }
    }

    @Test(arguments: [1, 2])
    func publicClaims(_ capacity: Int) async throws {
        let one: SwiftTLATesting.CheckReport
        let two: SwiftTLATesting.CheckReport
        let shared: SwiftTLATesting.CheckReport
        let split: SwiftTLATesting.CheckReport
        switch capacity {
        case 1:
            one = try await #check(OneOutlet1.self)
            two = try await #check(TwoOutlets1.self)
            shared = try await #check(SharedDesk.self, configuration: .init(capacity: 1))
            split = try await #check(SeparateDesks.self, configuration: .init(capacity: 1))
        case 2:
            one = try await #check(OneOutlet2.self)
            two = try await #check(TwoOutlets2.self)
            shared = try await #check(SharedDesk.self, configuration: .init(capacity: 2))
            split = try await #check(SeparateDesks.self, configuration: .init(capacity: 2))
        default:
            Issue.record("Unexpected capacity \(capacity)")
            return
        }
        #expect(one.claims["completed"] == .held)
        #expect(two.claims["completed"] == .held)
        #expect(shared.claims["oneWinner"] == .held)
        #expect(shared.claims["firstWins"] == .reached)
        #expect(shared.claims["secondWins"] == .reached)
        #expect(split.claims["noDenials"] == .held)
        #expect(split.claims["bothWin"] == .reached)
    }

    /// Compare the hand-composed clients with their own export. The native
    /// row comparison above separately relates these drivers to the linked forms.
    @Test(.enabled(if: pinnedTLCIsInstalled), arguments: [1, 2])
    func ownedGraphsMatchTLC(_ capacity: Int) throws {
        func compareOwned<Scenario: ModelValidationScenario>(
            _ scenario: Scenario, id: String, states: Int, moves: Int
        ) throws {
            let fixture = try checkedScenario(scenario, in: "../CheckFixtures/LoweringFixtures.swift")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (report, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario,
                caseID: "\(id)-\(capacity)", rendered: fixture, maximumStates: 100, in: directory)
            #expect(report.initialStates == 1)
            #expect(report.states == states)
            #expect(report.edges == moves)
        }
        let shared = CheckRequest<_CheckedSubject<SharedClients>>("SharedClients",
            configuration: .init(capacity: capacity), checking: [.completed], deadlock: nil)
        let separate = CheckRequest<_CheckedSubject<SeparateClients>>("SeparateClients",
            configuration: .init(capacity: capacity), checking: [.completed], deadlock: nil)
        try compareOwned(shared, id: "shared-clients", states: capacity == 1 ? 15 : 17, moves: capacity == 1 ? 16 : 20)
        try compareOwned(separate, id: "separate-clients", states: 16, moves: 24)
    }

    /// One physical graph. TLC additionally names a stutter when every
    /// process is done, including while its final message waits on a wire.
    /// Require exactly those loops, separately from all physical actions.
    private func match<Spec: SystemSpecification>(
        _ machine: SystemSnapshot<Spec>.Type, name: String, states: Int, moves: Int,
        file: String = "LinkedStockFixtures", processes: Bool = true
    ) throws where Spec.Configuration == EmptyModelConfiguration {
        typealias M = SystemSnapshot<Spec>
        let check = CheckRequest<M>(name, checking: Set(Spec.Property.allCases), deadlock: nil)
        let report = try check.checkReport(maximumStates: states)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        try #require(graph.states.count == states && graph.edgeCount == moves)
        for claim in Spec.Property.allCases {
            #expect(report.propertyResults[claim]?.observed == .satisfied)
        }
        let source = try checkedFixture("../CheckFixtures/\(file).swift")
        let declaration = try #require(source.models.first { $0.name.swift == name }, "\(source.diagnostics)")
        let module = try declaration.exported()
        let mapping = try #require(try LinkedProjection(model: declaration, names: module.identifiers))
        let bundle = TLAModuleBundle.external(root: .init(name: name, tla: module.tla, cfg: module.configuration))
        let end = module.identifiers.terminating?.text
        try #require((end != nil) == processes)
        let labels = (module.identifiers.orderedActions.map(\.text) + (end.map { [$0] } ?? [])).map {
            RenderedAction(sourceName: $0, arguments: [], renderedName: $0)
        }
        let root = try #require(graph.initialStates.first)
        let start = try mapping.state(root.exportedProjection(of: root))
        let positions = try PositionProjection(model: declaration, names: module.identifiers, nativeStart: { start })
        var keys: [M.Identity: CanonicalState] = [:]
        var finished: Set<CanonicalEdge> = []
        var physical: Set<CanonicalEdge> = []
        for state in graph.states {
            let projection = try state == root ? start : mapping.state(state.exportedProjection(of: state))
            var values = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            try positions?.restore(in: &values)
            let key = try CanonicalState(bindings: values.mapValues { try CanonicalValue($0) })
            keys[state] = key
            if let end, try !state._hasUnfinishedProcess {
                finished.insert(.init(source: key.key, action: end, target: key.key))
            }
        }
        try graph.forEachEdge { from, action, to in
            let call = try from.formalCall(for: action)
            let label = mapping.action(call).description
            let edge = CanonicalEdge(source: try #require(keys[from]).key, action: label, target: try #require(keys[to]).key)
            #expect(physical.insert(edge).inserted)
        }
        let actual = try observePinnedGraph(bundle, labels: labels)
        try #require(actual.isComplete && actual.outcome == .noViolation)
        #expect(actual.graph.states.count == states)
        #expect(Set(actual.graph.states.values) == Set(keys.values))
        let initial = try graph.initialStates.map { try #require(keys[$0]).key }
        #expect(actual.graph.initialStateKeys == Set(initial))
        #expect(Set(actual.graph.edges.filter { $0.action == end }) == finished)
        #expect(Set(actual.graph.edges.filter { $0.action != end }) == physical)
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func nestedRoomAtDelivery() throws {
        let source = try checkedFixture("../CheckFixtures/BoundRouteAdmissionFixtures.swift")
        let name = "RoomAtDelivery"
        let declaration = try #require(source.models.first { $0.name.swift == name }, "\(source.diagnostics)")
        let module = try declaration.exported()
        let bundle = TLAModuleBundle.external(root: .init(name: name, tla: module.tla, cfg: module.configuration))
        let labels = module.identifiers.orderedActions.map {
            RenderedAction(sourceName: $0.text, arguments: [], renderedName: $0.text)
        }
        let run = try observePinnedGraph(bundle, labels: labels)
        try #require(run.isComplete && run.outcome == .noViolation)
        let graph = run.graph
        try #require(graph.initialStateKeys.count == 1 && graph.states.count == 6 && graph.edges.count == 7)
        func next(_ source: CanonicalStateKey, _ action: String) throws -> CanonicalStateKey {
            let edges = graph.edges.filter { $0.source == source && $0.action == action }
            try #require(edges.count == 1)
            return try #require(edges.first?.target)
        }
        let start = try #require(graph.initialStateKeys.first)
        let posted = try next(next(start, "submit"), "relay_receive")
        let full = try next(posted, "submit")
        #expect(graph.edges.filter { $0.source == full }.map(\.action) == ["relay_sink_receive"])
        let drained = try next(posted, "relay_sink_receive")
        let ready = try next(full, "relay_sink_receive")
        #expect(try next(drained, "submit") == ready)
        #expect(try next(ready, "relay_receive") == drained)
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func linkedStartGraphs() throws {
        // Each choice pair stays in the receiver through all seven physical turns.
        try match(_CheckedSubject<SharedStartPair>.self, name: "SharedStartPair", states: 4 * 8, moves: 4 * 7,
                  file: "SystemInitialProductFixtures")
        try match(_CheckedSubject<IndependentStartPairs>.self, name: "IndependentStartPairs", states: 16 * 8, moves: 16 * 7,
                  file: "SystemInitialProductFixtures")
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func linkedGraphsMatchTLC() throws {
        try match(_CheckedSubject<DomainRestrictedCaller>.self, name: "DomainRestrictedCaller", states: 5, moves: 4,
                  file: "LinkedDeliveryDomainFixtures")
        try match(_CheckedSubject<InterleavedDeliveries>.self, name: "InterleavedDeliveries", states: 6, moves: 5,
                  file: "BoundRouteAdmissionFixtures", processes: false)
        try match(_CheckedSubject<FilteredRoomBell>.self, name: "FilteredRoomBell", states: 8, moves: 8,
                  file: "BoundRouteAdmissionFixtures", processes: false)
        try match(_CheckedSubject<UnfilteredRoomBell>.self, name: "UnfilteredRoomBell", states: 8, moves: 8,
                  file: "BoundRouteAdmissionFixtures", processes: false)
        try match(_CheckedSubject<SelectOne>.self, name: "SelectOne", states: 8, moves: 8, file: "PublicationRoomFixtures")
        try match(_CheckedSubject<SelectBoth>.self, name: "SelectBoth", states: 11, moves: 12, file: "PublicationRoomFixtures")
        try match(_CheckedSubject<FilteredBatch>.self, name: "FilteredBatch", states: 41, moves: 60, file: "PublicationRoomFixtures")
        try match(_CheckedSubject<OneOutlet1>.self, name: "OneOutlet1", states: 15, moves: 16)
        try match(_CheckedSubject<OneOutlet2>.self, name: "OneOutlet2", states: 17, moves: 20)
        try match(_CheckedSubject<TwoOutlets1>.self, name: "TwoOutlets1", states: 16, moves: 24)
        try match(_CheckedSubject<TwoOutlets2>.self, name: "TwoOutlets2", states: 16, moves: 24)
        try match(_CheckedSubject<SingleCounters>.self, name: "SingleCounters", states: 27, moves: 36, file: "DirectedCallsFixtures")
        try match(_CheckedSubject<NarrowCounters>.self, name: "NarrowCounters", states: 29, moves: 40, file: "DirectedCallsFixtures")
    }
}
