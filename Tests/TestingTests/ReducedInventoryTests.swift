@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting
import Testing

struct ReducedInventoryTests {
    private typealias Machine = ReducedInventoryStore.Machine
    private static let selected: Set<Machine.Property> = [
        .noDoubleAllocation, .successRequiresAnswer, .exactlyOneAfterBothAnswers, .checkoutWins, .warehouseWins
    ]

    @Test("An ordinary safety and reachability check merges unused inventory detail at its one owner")
    func automaticReduction() async throws {
        let report = try await reportForReducedInventoryStore()
        let full = try await reportForReducedInventoryStoreConcrete()
        let roles = try #require(report.linkedRoles)
        #expect(roles.map(\.name) == ["inventory"])
        let role = try #require(roles.first)
        #expect(Set(role.producers) == ["checkout.inventory", "warehouse.inventory"])
        #expect(role.capacity == 2 && Machine.capacities == [2, 2])
        #expect(role.states == 3)
        #expect(role.classes == 2)
        #expect(role.fallback == nil)
        #expect(report.exploredKeys == 31)
        // The five starts-before-service have one debug value. Each of the remaining 26 states
        // has two independent choices of the last serviced request's debug value.
        #expect(full.distinctStates == 57)
        #expect(report.distinctStates == nil)
        #expect(report.claims == full.claims)
        for invariant in ["noDoubleAllocation", "successRequiresAnswer", "exactlyOneAfterBothAnswers"] {
            #expect(report.claims[invariant] == .held)
        }
        #expect(report.replayedLinkedWitnesses == true)

        let start = try Machine.makeMachine()
        for (claim, winner, loser, firstOperation, secondOperation) in [
            ("checkoutWins", "checkout", "warehouse", "reserve", "remove"),
            ("warehouseWins", "warehouse", "checkout", "remove", "reserve")
        ] {
            #expect(report.claims[claim] == .reached)
            let witness = try #require(report.witnesses[claim])
            #expect(witness.steps.count == 9)
            #expect(witness.steps.count == full.witnesses[claim]?.steps.count)
            let turns = witness.steps.compactMap(\.turn)
            let delivered = turns.flatMap(\.events.delivered)
            #expect(delivered.filter { $0.receiver == "inventory" }.map(\.sender) == [winner, loser])
            #expect(delivered.filter { $0.receiver == "inventory" }.map(\.effect) == [firstOperation, secondOperation])
            let replies = delivered.filter { $0.sender == "inventory" }
            #expect(replies.map(\.receiver) == [winner, loser])
            #expect(replies.map(\.arguments) == [[.bool(true)], [.bool(false)]])
            #expect(replies.compactMap { $0.address?.caller } == [winner, loser])
            let property = try #require(Machine.Property.allCases.firstIndex {
                Machine.formalPropertyNames[$0] == claim
            })
            try start.verify(turns, property: property)
        }
    }

    /// Keep the complete ordered transport label. A move whose target projects
    /// into the same class can still produce a different message or address.
    private struct Edge: Hashable {
        let action: Machine.Action
        let events: RecordedTurn.Events
        let outputs: [TransitionEffectObservation]
        let target: SystemSnapshot

        // Events are Equatable. Keep their full comparison in synthesized equality.
        func hash(into hasher: inout Hasher) {
            hasher.combine(action)
            hasher.combine(target)
        }
    }

    private struct GraphEdge: Hashable {
        let action: Machine.Action
        let target: SystemSnapshot
    }

    @Test("Every concrete source row has exactly the representative's projected labeled successors")
    func projectedRows() throws {
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let request = CheckRequest<Machine>("ReducedInventoryStore", checking: Self.selected, deadlock: nil)
        let concrete = try request.checkReport(maximumStates: 200)
        guard case .exhausted(let full) = concrete.outcome else {
            Issue.record("The concrete graph must close: \(concrete)")
            return
        }
        let selection = Set(Machine.Property.allCases.enumerated().compactMap {
            Self.selected.contains($0.element) ? $0.offset : nil
        })
        let nodes = try root.topology(starts.map(\.snapshot), selection: selection, prefix: "")
        let plan = try LinkedSearch(nodes)
        try #require(plan.roles.map(\.classes) == [2])
        let projected = try request.checkReport(initial: starts, maximumStates: 200, plan: plan)
        guard case .exhausted(let reduced) = projected.outcome else {
            Issue.record("The reduced graph must close: \(projected)")
            return
        }
        #expect(full.states.count == 57)
        #expect(reduced.states.count == 31)
        #expect(try Set(full.initialStates.map(plan.key)) == Set(reduced.initialStates.map(plan.key)))
        #expect(try Set(full.states.map(plan.key)) == Set(reduced.states.map(plan.key)))

        func row(_ snapshot: SystemSnapshot, in graph: ReachabilityGraph<Machine>) throws -> Set<Edge> {
            let machine = Machine(members: snapshot.members, queues: snapshot.queues, configuration: snapshot.configuration)
            var context = CheckingContext(registers: Machine.CheckingRegisters())
            let steps = try machine.steps(checking: &context)
            let actual = try Set(steps.map { GraphEdge(action: $0.action, target: try plan.key($0.machine.snapshot)) })
            let recorded = try Set((graph.transitions[snapshot] ?? []).map {
                GraphEdge(action: $0.action, target: try plan.key($0.target))
            })
            #expect(actual == recorded)
            return try Set(steps.map { step in
                let recordedTurn = try step.machine._recordedTurn(step.action, from: snapshot, to: step.machine.snapshot)
                let turn = try #require(recordedTurn)
                return Edge(action: step.action, events: turn.events, outputs: step.outputs,
                            target: try plan.key(step.machine.snapshot))
            })
        }

        var reducedRows: [SystemSnapshot: Set<Edge>] = [:]
        for snapshot in reduced.states {
            let key = try plan.key(snapshot)
            let successors = try row(snapshot, in: reduced)
            let previous = reducedRows.updateValue(successors, forKey: key)
            #expect(previous == nil)
        }
        for snapshot in full.states {
            let key = try plan.key(snapshot)
            let expected = try #require(reducedRows[key])
            #expect(try row(snapshot, in: full) == expected)
        }
        #expect(reducedRows.values.reduce(0) { $0 + $1.count } == 44)
    }

    @Test("A setting that makes the debug value affect the next reserve prevents merging")
    func observableDebug() async throws {
        let report = try await reportForObservableInventoryStore()
        let full = try await reportForObservableInventoryStoreConcrete()
        let roles = try #require(report.linkedRoles)
        #expect(roles.map(\.name) == ["inventory"])
        let role = try #require(roles.first)
        #expect(role.states == 3)
        #expect(role.classes == 3)
        #expect(role.fallback == "no equivalent states")
        #expect(report.exploredKeys == nil)
        #expect(report.distinctStates == full.distinctStates)
        #expect(report.claims == full.claims)
        // Remove first grants the original unit; the later reserve grants another
        // only if remove saved debug 1. Erasing that distinction changes behavior.
        #expect(report.claims["bothWin"] == .reached)
        #expect(report.claims["checkoutWins"] == .reached)
        #expect(report.claims["warehouseWins"] == .reached)
        let witness = try #require(report.witnesses["bothWin"])
        let replies = witness.steps.compactMap(\.turn).flatMap(\.events.delivered).filter { $0.sender == "inventory" }
        #expect(replies.map(\.receiver) == ["warehouse", "checkout"])
        #expect(replies.map(\.arguments) == [[.bool(true)], [.bool(true)]])
        let start = try ObservableInventoryStore.Machine.makeMachine()
        let property = try #require(ObservableInventoryStore.Machine.Property.allCases.firstIndex {
            ObservableInventoryStore.Machine.formalPropertyNames[$0] == "bothWin"
        })
        try start.verify(witness.steps.compactMap(\.turn), property: property)
    }
}

private func reportForReducedInventoryStore() async throws -> SwiftTLATesting.CheckReport {
    try await #check(ReducedInventoryStore.self, claims: \.noDoubleAllocation, \.successRequiresAnswer,
                                      \.exactlyOneAfterBothAnswers, \.checkoutWins, \.warehouseWins)
}
private func reportForReducedInventoryStoreConcrete() async throws -> SwiftTLATesting.CheckReport {
    try await #check(ReducedInventoryStore.self, claims: \.noDoubleAllocation, \.successRequiresAnswer,
                                    \.exactlyOneAfterBothAnswers, \.checkoutWins, \.warehouseWins, maximumStates: 200)
}
private func reportForObservableInventoryStore() async throws -> SwiftTLATesting.CheckReport {
    try await #check(ObservableInventoryStore.self, claims: \.bothWin, \.checkoutWins, \.warehouseWins)
}
private func reportForObservableInventoryStoreConcrete() async throws -> SwiftTLATesting.CheckReport {
    try await #check(ObservableInventoryStore.self, claims: \.bothWin, \.checkoutWins, \.warehouseWins,
                                    maximumStates: 200)
}
