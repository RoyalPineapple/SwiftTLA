@_spi(Checking) @testable import SwiftTLA
import Testing

struct SharedReplyTests {
    /// Each request has a distinct caller. The FIFO may hold both answers only when it has room for both.
    @Test func directedReturnAndActorSettlement() async throws {
        try await check(TwoRequesters1._SwiftTLASystem.self, capacity: 1)
        try await check(TwoRequesters2._SwiftTLASystem.self, capacity: 2)
        try await check(TwoRequesters3._SwiftTLASystem.self, capacity: 3)
    }

    private func check<S: SystemSpecification>(_: S.Type, capacity: Int) async throws
    where S.Configuration == EmptyModelConfiguration, SystemSnapshot<S>.Gateway == NoServices {
        typealias M = SystemSnapshot<S>
        let start = try M(configuredWith: .init())
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 1_000,
            checking: ModelChecks(properties: Set(M.Property.allCases), checkDeadlock: true))
        #expect(graph.safetyViolations.isEmpty)
        let roles: Set<String> = ["left", "right"]
        let outbox = try #require(start.wires.firstIndex {
            $0.carried == nil && S.members[$0.linkedMember].role == "service"
        })
        var simultaneous = false
        var winners: Set<String> = []
        for state in graph.states {
            let answers = state.queues[outbox].pending
            try #require(answers.count <= capacity)
            if answers.count == 2 {
                let recipients = Set(answers.compactMap { $0.address?.path.first })
                #expect(recipients == roles)
                simultaneous = true
            }
            guard graph.actions(leaving: state).isEmpty else { continue }
            #expect(state.queues.allSatisfy { $0.pending.isEmpty })
            let projection = try start.exportedProjection(of: state)
            var accepted: [String] = []
            for role in roles {
                let entry = try #require(projection.entries.first { $0.token.description == role })
                guard case .record(let fields) = entry.value else {
                    Issue.record("Missing caller record for \(role)"); return
                }
                #expect(fields.value(named: "answered") == .bool(true))
                if fields.value(named: "accepted") == .bool(true) { accepted.append(role) }
            }
            try #require(accepted.count == 1)
            winners.formUnion(accepted)
        }
        #expect(winners == roles)
        #expect(simultaneous == (capacity > 1))
        let paths = CheckedGraph(graph)
        for seed in RunsStayInCheck.seeds {
            let log = StepLog<M>()
            let actor = try await MachineActor(machine: start, using: SeededRandom(seed: seed),
                observing: { log.append($0) }, handler: nil)
            try await actor.settle()
            let committed = log.all
            #expect(!committed.isEmpty)
            #expect(paths.refuses(committed, from: start.snapshot, requireTerminal: true) == nil)
        }
    }
}
