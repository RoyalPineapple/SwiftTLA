import Foundation
@testable import SwiftTLA
@testable import SwiftTLATesting
import SwiftTLAMacros
import Testing

@TLAModel
struct TripleScopeStore {
    @Linked var firstStock = ReducedInventory(debugChangesReserve: true)
    @Linked var secondStock = ReducedInventory(debugChangesReserve: true)
    @Linked var damagedStock = ReducedInventory(debugChangesReserve: true)
    @Owned private(set) var firstBuyer = ReducedCheckout(inventory: \Self.$firstStock)
    @Owned private(set) var secondBuyer = ReducedCheckout(inventory: \Self.$secondStock)
    @Owned private(set) var warehouse = ReducedWarehouse(inventory: \Self.$damagedStock)

    @Reachable var allWin: Bool {
        firstBuyer.answered && firstBuyer.reserved && secondBuyer.answered && secondBuyer.reserved
            && warehouse.answered && warehouse.removed
    }
}

struct TripleScopeTests {
    private typealias Machine = TripleScopeStore.Machine

    private struct StockState: Hashable {
        let available: Bool
        let debug: Int
    }

    /// Check the installed representatives of actual reachable root snapshots,
    /// including the different equivalences of the two operation scopes.
    private func verifyProjection(_ plan: LinkedSearch, states: [SystemSnapshot]) throws {
        for (role, reserve) in [("firstStock", true), ("secondStock", true), ("damagedStock", false)] {
            let position = try #require(TripleScopeStore._SwiftTLASystem.members.firstIndex { $0.role == role })
            var classes: [StockState: Set<SystemMemberState>] = [:]
            for snapshot in states {
                let stock = try snapshot.members[position].machine(as: ReducedInventory.Machine.self)
                let local = StockState(available: stock.state.available, debug: stock.state.debug)
                let projected = try plan.key(snapshot)
                classes[local, default: []].insert(projected.members[position])
            }
            let initial = try #require(classes[.init(available: true, debug: 0)])
            let spentZero = try #require(classes[.init(available: false, debug: 0)])
            let spentOne = try #require(classes[.init(available: false, debug: 1)])
            #expect(classes.count == 3)
            #expect(initial.count == 1 && spentZero.count == 1 && spentOne.count == 1)
            if reserve {
                #expect(initial == spentOne && initial != spentZero)
            } else {
                #expect(spentZero == spentOne && initial != spentOne)
            }
        }
    }

    @Test("Three independent positions use one cold union discovery and two distinct operation scopes")
    func coldAndWarm() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let goal = try #require(Machine.Property.allCases.first { Machine.formalPropertyNames[$0] == "allWin" })
        let selected: Set<Machine.Property> = [goal]
        let selection = Set(Machine.Property.allCases.enumerated().compactMap { selected.contains($0.element) ? $0.offset : nil })
        let nodes = try root.topology(starts.map(\.snapshot), selection: selection, prefix: "")
        let cold = try LinkedSearch(nodes, storage: storage)
        #expect(cold.analyses == 1 && cold.discoveryStates == 3)
        #expect(cold.roles.map(\.name) == ["firstStock", "secondStock", "damagedStock"])
        #expect(cold.roles.map(\.operations) == [["reserve"], ["reserve"], ["remove"]])
        #expect(cold.roles.map(\.states) == [3, 3, 3])
        #expect(cold.roles.map(\.classes) == [2, 2, 2])
        #expect(cold.roles.allSatisfy { $0.fallback == nil })
        let receipts = cold.roles.compactMap(\.reduction)
        try #require(receipts.count == 3)
        let handles = receipts.compactMap(\.handle)
        try #require(handles.count == 3)
        #expect(handles[0] == handles[1] && handles[0] != handles[2])
        #expect(receipts.filter(\.built).count == 1)
        #expect(receipts.filter(\.partitioned).count == 2)
        #expect(receipts.allSatisfy { !$0.loaded })

        let warm = try LinkedSearch(nodes, storage: storage)
        #expect(warm.analyses == 0 && warm.discoveryStates == 0)
        #expect(warm.roles.map(\.classes) == [2, 2, 2])
        let cached = warm.roles.compactMap(\.reduction)
        try #require(cached.count == 3)
        #expect(cached.compactMap(\.handle) == handles)
        #expect(cached.allSatisfy { $0.loaded && !$0.built && !$0.partitioned })

        let request = CheckRequest<Machine>("TripleScopeStore", checking: selected, deadlock: nil)
        let concrete = try request.checkReport(maximumStates: 2_000)
        let reduced = try request.checkReport(initial: starts, maximumStates: 2_000, plan: cold)
        let reused = try request.checkReport(initial: starts, maximumStates: 2_000, plan: warm)
        guard case .exhausted(let full) = concrete.outcome,
              case .exhausted(let small) = reduced.outcome,
              case .exhausted(let cachedGraph) = reused.outcome else {
            Issue.record("All three searches must exhaust")
            return
        }
        try verifyProjection(cold, states: full.states)
        try verifyProjection(warm, states: full.states)
        let concreteKeys = try Set(full.states.map(cold.key))
        let reducedKeys = try Set(small.states.map(cold.key))
        let cachedKeys = try Set(cachedGraph.states.map(warm.key))
        #expect(concreteKeys == reducedKeys && cachedKeys == reducedKeys)
        #expect(small.states.count < full.states.count)

        for report in [concrete, reduced, reused] {
            #expect(report.propertyResults[goal]?.observed == .satisfied)
        }
        for graph in [full, small, cachedGraph] {
            guard case .reached(let snapshot) = graph.reachabilityResults[goal] else {
                Issue.record("All three independent callers must win")
                continue
            }
            let witness = Machine(members: snapshot.members, queues: snapshot.queues, configuration: snapshot.configuration)
            let matched = try witness.matchedReachabilityProperties(checking: selected)
            #expect(Set(matched) == [goal])
            for role in ["firstStock", "secondStock", "damagedStock"] {
                let position = try #require(TripleScopeStore._SwiftTLASystem.members.firstIndex { $0.role == role })
                let stock = try snapshot.members[position].machine(as: ReducedInventory.Machine.self)
                #expect(!stock.state.available)
            }
        }
    }
}
