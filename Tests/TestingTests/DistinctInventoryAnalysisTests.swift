@testable import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

@Fair @TLAModel
struct RepeatInventoryBuyer {
    @Linked var inventory: ReducedInventory
    private(set) var first = false
    private(set) var second = false
    private(set) var finished = false

    @Process private mutating func buy() async throws {
        first = try await inventory.reserve()
        second = try await inventory.reserve()
        finished = true
    }
}

@TLAModel
struct DistinctInventoryAnalysisStore {
    let rightDebugChangesReserve: Bool
    @Linked var leftStock = ReducedInventory(debugChangesReserve: false)
    @Linked var rightStock: ReducedInventory
    @Owned private(set) var leftBuyer = RepeatInventoryBuyer(inventory: \Self.$leftStock)
    @Owned private(set) var rightBuyer = RepeatInventoryBuyer(inventory: \Self.$rightStock)

    init(rightDebugChangesReserve: Bool) {
        self.rightDebugChangesReserve = rightDebugChangesReserve
        rightStock = ReducedInventory(debugChangesReserve: rightDebugChangesReserve)
    }

    @Invariant var leftNeverWinsTwice: Bool { !leftBuyer.second }
    @Invariant var finishedBuyersGotFirstAnswer: Bool {
        (!leftBuyer.finished || leftBuyer.first) && (!rightBuyer.finished || rightBuyer.first)
    }
    @Reachable var bothDone: Bool { leftBuyer.finished && rightBuyer.finished && leftBuyer.first && rightBuyer.first }
    @Reachable var rightWinsTwice: Bool {
        leftBuyer.finished && rightBuyer.finished && leftBuyer.first && rightBuyer.first && rightBuyer.second
    }
}

struct DistinctInventoryAnalysisTests {
    private typealias Machine = DistinctInventoryAnalysisStore.Machine

    private func inventory(_ machine: Machine, role: String) throws -> ReducedInventory.Machine {
        let index = try #require(DistinctInventoryAnalysisStore._SwiftTLASystem.members.firstIndex { $0.role == role })
        return try #require(machine.snapshot.members[index].base as? ReducedInventory.Machine)
    }

    @Test("Build one complete graph for equivalent leaves and charge each different configuration once", arguments: [false, true])
    func uniqueBuilds(rightObservable: Bool) throws {
        let start = try Machine.makeMachine(configuration: .init(rightDebugChangesReserve: rightObservable))
        let nodes = try start.topology([start.snapshot], selection: Set(Array(Machine.Property.allCases).indices), prefix: "")
        let plan = try LinkedSearch(nodes)
        #expect(plan.analyses == (rightObservable ? 2 : 1))
        #expect(plan.discoveryStates == (rightObservable ? 6 : 3))
        #expect(plan.roles.map(\.states) == [3, 3])
        #expect(plan.roles.map(\.edges) == [6, 6])
        #expect(plan.roles.map(\.classes) == [2, 2])
        let compared = try plan.comparisonRows()
        #expect(compared.map(\.role) == ["leftStock", "rightStock"])
        for entry in compared {
            let initial = try #require(entry.values.first { $0.0.value(named: "available") == .bool(true) })
            let spentZero = try #require(entry.values.first {
                $0.0.value(named: "available") == .bool(false) && $0.0.value(named: "debug") == .int(0)
            })
            let spentOne = try #require(entry.values.first {
                $0.0.value(named: "available") == .bool(false) && $0.0.value(named: "debug") == .int(1)
            })
            if entry.role == "rightStock" && rightObservable {
                // In the reserve-only domain, initial and spent-with-debug-one
                // both grant the request and expose the same two successors.
                #expect(initial.1 == spentOne.1)
                #expect(initial.1 != spentZero.1)
            } else {
                #expect(spentZero.1 == spentOne.1)
                #expect(initial.1 != spentZero.1)
            }
        }
    }

    @Test("Equal or different constructor settings leave each declared service at its own position",
          arguments: [false, true])
    func independentlyServed(rightObservable: Bool) throws {
        let start = try Machine.makeMachine(configuration: .init(rightDebugChangesReserve: rightObservable))
        #expect(Machine.capacities == [1, 1, 1, 1])
        let leftStart = try inventory(start, role: "leftStock")
        let rightStart = try inventory(start, role: "rightStock")
        #expect(leftStart.state.available && rightStart.state.available)
        #expect(leftStart.state.debug == 0 && rightStart.state.debug == 0)

        var context = CheckingContext(registers: Machine.CheckingRegisters())
        let starts = try start.steps(checking: &context)
        try #require(starts.count == 2)
        for (role, other, caller) in [("leftStock", "rightStock", "leftBuyer"), ("rightStock", "leftStock", "rightBuyer")] {
            let enqueued = try #require(starts.first { step in
                step.machine.snapshot.queues.flatMap { $0 }.contains { $0.address?.caller == caller }
            })
            let alternatives = try enqueued.machine.steps(checking: &context)
            var outcomes: [Machine] = []
            for step in alternatives {
                let stock = try inventory(step.machine, role: role)
                let untouched = try inventory(step.machine, role: other)
                #expect(untouched.state.available && untouched.state.debug == 0)
                if !stock.state.available {
                    outcomes.append(step.machine)
                    let recorded = try step.machine._recordedTurn(step.action, from: enqueued.machine.snapshot, to: step.machine.snapshot)
                    let turn = try #require(recorded)
                    #expect(turn.events.delivered.first?.sender == caller)
                    #expect(turn.events.delivered.first?.receiver == role)
                    #expect(turn.events.queued.first?.sender == role)
                    #expect(turn.events.queued.first?.receiver == caller)
                    #expect(turn.events.queued.first?.arguments == [.bool(true)])
                }
            }
            try #require(outcomes.count == 2)
            let first = try inventory(outcomes[0], role: role)
            let second = try inventory(outcomes[1], role: role)
            #expect(Set([first.state.debug, second.state.debug]) == [0, 1])
        }
    }

    @Test("Analysis keeps separate scopes and outcomes when equal inventory settings are changed at only one site",
          arguments: [false, true])
    func configurationScopes(rightObservable: Bool) async throws {
        let checked = try await distinctAnalysis(rightObservable: rightObservable)
        let concrete = try await distinctConcrete(rightObservable: rightObservable)
        #expect(checked.claims == concrete.claims)
        #expect(checked.claims["leftNeverWinsTwice"] == .held)
        #expect(checked.claims["finishedBuyersGotFirstAnswer"] == .held)
        #expect(checked.claims["bothDone"] == .reached)
        #expect(checked.claims["rightWinsTwice"] == (rightObservable ? .reached : .notReached))
        let roles = try #require(checked.linkedRoles)
        #expect(roles.map(\.name) == ["leftStock", "rightStock"])
        let left = try #require(roles.first { $0.name == "leftStock" })
        let right = try #require(roles.first { $0.name == "rightStock" })
        #expect(left.producers == ["leftBuyer.inventory"])
        #expect(right.producers == ["rightBuyer.inventory"])
        #expect(left.operations == ["reserve"] && right.operations == ["reserve"])
        #expect(left.states == 3 && left.edges == 6 && left.classes == 2 && left.fallback == nil)
        #expect(right.states == 3 && right.edges == 6 && right.classes == 2 && right.fallback == nil)
        #expect(checked.replayedLinkedWitnesses == true)

        let claim = rightObservable ? "rightWinsTwice" : "bothDone"
        let witness = try #require(checked.witnesses[claim])
        let turns = witness.steps.compactMap(\.turn)
        let replies = turns.flatMap(\.events.delivered).filter { $0.sender == "leftStock" || $0.sender == "rightStock" }
        for (role, caller, expected) in [
            ("leftStock", "leftBuyer", [TLAValue.bool(true), .bool(false)]),
            ("rightStock", "rightBuyer", [.bool(true), .bool(rightObservable)])
        ] {
            let addressed = replies.filter { $0.sender == role }
            #expect(addressed.map(\.receiver) == [caller, caller])
            #expect(addressed.map(\.arguments) == expected.map { [$0] })
            #expect(addressed.compactMap(\.address).map(\.caller) == [caller, caller])
            #expect(Set(addressed.compactMap(\.address).map(\.site)).count == 2)
        }
        let start = try Machine.makeMachine(configuration: .init(rightDebugChangesReserve: rightObservable))
        let property = try #require(Machine.Property.allCases.firstIndex {
            Machine.formalPropertyNames[$0] == claim
        })
        try start.verify(turns, property: property)
    }
}

private func distinctAnalysis(rightObservable: Bool) async throws -> SwiftTLATesting.CheckReport {
    if rightObservable {
        return try await #check(DistinctInventoryAnalysisStore.self, configuration: .init(rightDebugChangesReserve: true))
    }
    return try await #check(DistinctInventoryAnalysisStore.self, configuration: .init(rightDebugChangesReserve: false))
}

private func distinctConcrete(rightObservable: Bool) async throws -> SwiftTLATesting.CheckReport {
    if rightObservable {
        return try await #check(DistinctInventoryAnalysisStore.self, configuration: .init(rightDebugChangesReserve: true), maximumStates: 2_000)
    }
    return try await #check(DistinctInventoryAnalysisStore.self, configuration: .init(rightDebugChangesReserve: false), maximumStates: 2_000)
}
