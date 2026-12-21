import Foundation
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLATesting
import Testing

@TLAModel
struct UnionInventory {
    private(set) var available = true
    private(set) var lastOperation = 0

    @Action mutating func reserve() -> Bool {
        let granted = available
        available = false
        lastOperation = 1
        return granted
    }

    @Action mutating func remove() -> Bool {
        let granted = available
        available = false
        lastOperation = 2
        return granted
    }

    // No producer calls this. Admitting it would add a fourth state to discovery.
    @Action mutating func restock() -> Bool {
        let changed = !available
        available = true
        lastOperation = 3
        return changed
    }
}

@Fair @TLAModel
struct UnionCheckout {
    @Linked var inventory: UnionInventory
    private(set) var granted = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        granted = try await inventory.reserve()
        answered = true
    }
}

@Fair @TLAModel
struct UnionWarehouse {
    @Linked var inventory: UnionInventory
    private(set) var granted = false
    private(set) var answered = false

    @Process private mutating func reportDamage() async throws {
        granted = try await inventory.remove()
        answered = true
    }
}

@TLAModel
struct IndependentUnionStore {
    @Linked(capacity: 2) var first = UnionInventory()
    @Linked(capacity: 2) var second = UnionInventory()
    @Owned private(set) var checkout = UnionCheckout(inventory: \Self.$first)
    @Owned private(set) var warehouse = UnionWarehouse(inventory: \Self.$second)

    @Reachable var bothGranted: Bool { checkout.granted && warehouse.granted }
    @Reachable var anyDenied: Bool {
        (checkout.answered && !checkout.granted) || (warehouse.answered && !warehouse.granted)
    }
}

@TLAModel
struct SharedUnionStore {
    @Linked(capacity: 2) var inventory = UnionInventory()
    @Owned private(set) var checkout = UnionCheckout(inventory: \Self.$inventory)
    @Owned private(set) var warehouse = UnionWarehouse(inventory: \Self.$inventory)

    @Invariant var oneGrantWhenDone: Bool {
        !checkout.answered || !warehouse.answered || checkout.granted != warehouse.granted
    }
    @Reachable var bothGranted: Bool { checkout.granted && warehouse.granted }
    @Reachable var checkoutWins: Bool { checkout.granted && warehouse.answered && !warehouse.granted }
    @Reachable var warehouseWins: Bool { warehouse.granted && checkout.answered && !checkout.granted }
}

@TLAModel
struct IndependentScopedInventoryStore {
    @Linked(capacity: 2) var first = ReducedInventory(debugChangesReserve: true)
    @Linked(capacity: 2) var second = ReducedInventory(debugChangesReserve: true)
    @Owned private(set) var checkout = ReducedCheckout(inventory: \Self.$first)
    @Owned private(set) var warehouse = ReducedWarehouse(inventory: \Self.$second)

    @Reachable var bothGranted: Bool { checkout.answered && warehouse.answered && checkout.reserved && warehouse.removed }
    @Reachable var anyDenied: Bool {
        (checkout.answered && !checkout.reserved) || (warehouse.answered && !warehouse.removed)
    }
}

struct UnionAnalysisTests {
    @Test("Separate owners share the required action table but never consume each other's unit")
    func separateOwners() async throws {
        typealias Machine = IndependentUnionStore.Machine
        let start = try Machine.makeMachine()
        let nodes = try start.topology([start.snapshot], selection: Set(Array(Machine.Property.allCases).indices), prefix: "")
        let plan = try LinkedSearch(nodes)
        #expect(plan.roles.map(\.name) == ["first", "second"])
        #expect(plan.roles.map(\.operations) == [["reserve"], ["remove"]])
        #expect(plan.roles.map(\.producers) == [["checkout.inventory"], ["warehouse.inventory"]])
        #expect(plan.analyses == 1)
        #expect(plan.discoveryStates == 3)
        // The shared exploration reaches three states. Each local scope reaches
        // just its own empty marker. Restock would add a fourth state to discovery.
        #expect(plan.roles.map(\.states) == [2, 2])
        #expect(plan.roles.map(\.edges) == [2, 2])
        #expect(plan.roles.map(\.classes) == [2, 2])
        #expect(Machine.capacities == [2, 2, 2, 2])
        #expect(start.snapshot.queues.count == 4)

        let checked = try await #check(IndependentUnionStore.self)
        let concrete = try await #check(IndependentUnionStore.self, maximumStates: 500)
        #expect(checked.claims == concrete.claims)
        #expect(checked.claims["bothGranted"] == .reached)
        #expect(checked.claims["anyDenied"] == .notReached)
        #expect(checked.witnesses["anyDenied"] == nil)
        #expect(checked.distinctStates == concrete.distinctStates)
        let witness = try #require(checked.witnesses["bothGranted"])
        let messages = witness.steps.compactMap(\.turn).flatMap(\.events.delivered)
        for (role, caller, operation) in [("first", "checkout", "reserve"), ("second", "warehouse", "remove")] {
            let requests = messages.filter { $0.receiver == role }
            #expect(requests.map(\.sender) == [caller])
            #expect(requests.map(\.effect) == [operation])
            let replies = messages.filter { $0.sender == role }
            #expect(replies.map(\.receiver) == [caller])
            #expect(replies.map(\.arguments) == [[.bool(true)]])
        }
    }

    @Test("Aliases union both callers at the same owner and the first request wins its only unit")
    func sharedOwner() async throws {
        typealias Machine = SharedUnionStore.Machine
        let start = try Machine.makeMachine()
        let nodes = try start.topology([start.snapshot], selection: Set(Array(Machine.Property.allCases).indices), prefix: "")
        let plan = try LinkedSearch(nodes)
        #expect(plan.roles.map(\.name) == ["inventory"])
        #expect(plan.roles.map(\.operations) == [["remove", "reserve"]])
        let owner = try #require(plan.roles.first)
        #expect(Set(owner.producers) == ["checkout.inventory", "warehouse.inventory"])
        #expect(plan.analyses == 1)
        #expect(plan.discoveryStates == 3)
        #expect(plan.roles.map(\.edges) == [6])
        #expect(plan.roles.map(\.classes) == [2])
        #expect(Machine.capacities == [2, 2])
        #expect(start.snapshot.queues.count == 2)

        let checked = try await #check(SharedUnionStore.self)
        let concrete = try await #check(SharedUnionStore.self, maximumStates: 500)
        #expect(checked.claims == concrete.claims)
        #expect(checked.claims["oneGrantWhenDone"] == .held)
        #expect(checked.claims["bothGranted"] == .notReached)
        #expect(checked.witnesses["bothGranted"] == nil)
        #expect(checked.replayedLinkedWitnesses == true)
        for (claim, first, second, operations) in [
            ("checkoutWins", "checkout", "warehouse", ["reserve", "remove"]),
            ("warehouseWins", "warehouse", "checkout", ["remove", "reserve"])
        ] {
            #expect(checked.claims[claim] == .reached)
            let witness = try #require(checked.witnesses[claim])
            let messages = witness.steps.compactMap(\.turn).flatMap(\.events.delivered)
            let requests = messages.filter { $0.receiver == "inventory" }
            #expect(requests.map(\.sender) == [first, second])
            #expect(requests.map(\.effect) == operations)
            let replies = messages.filter { $0.sender == "inventory" }
            #expect(replies.map(\.receiver) == [first, second])
            #expect(replies.map(\.arguments) == [[.bool(true)], [.bool(false)]])
        }
    }

    @Test("An independent reserve-only and remove-only scope each has two classes even though their union needs three")
    func separateScopedPartitions() async throws {
        typealias Machine = IndependentScopedInventoryStore.Machine
        let start = try Machine.makeMachine()
        let nodes = try start.topology([start.snapshot], selection: Set(Array(Machine.Property.allCases).indices), prefix: "")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ReductionStorage(root: root)
        let cold = try LinkedSearch(nodes, storage: storage)
        #expect(cold.analyses == 1 && cold.discoveryStates == 3)
        #expect(cold.roles.map(\.name) == ["first", "second"])
        #expect(cold.roles.map(\.operations) == [["reserve"], ["remove"]])
        #expect(cold.roles.map(\.states) == [3, 3])
        #expect(cold.roles.map(\.edges) == [6, 6])
        #expect(cold.roles.map(\.classes) == [2, 2])
        #expect(cold.roles.allSatisfy { $0.fallback == nil })
        let coldSummaries = cold.roles.compactMap(\.reduction)
        try #require(coldSummaries.count == 2)
        #expect(coldSummaries.filter { $0.built }.count == 1)
        #expect(coldSummaries.filter { $0.partitioned }.count == 2)
        #expect(coldSummaries.allSatisfy { !$0.loaded })
        let handles = coldSummaries.compactMap(\.handle)
        try #require(handles.count == 2)
        #expect(Set(handles).count == 2)
        #expect(coldSummaries[0].behavior != coldSummaries[1].behavior)

        let warm = try LinkedSearch(nodes, storage: storage)
        #expect(warm.analyses == 0 && warm.discoveryStates == 0)
        let loaded = warm.roles.compactMap(\.reduction)
        try #require(loaded.count == 2)
        #expect(loaded.compactMap(\.handle) == handles)
        #expect(loaded.allSatisfy { $0.loaded && !$0.built && !$0.partitioned })
        #expect(warm.roles.map(\.classes) == [2, 2])
        let coldKey = try cold.key(start.snapshot)
        let warmKey = try warm.key(start.snapshot)
        #expect(coldKey == warmKey)

        let request = CheckRequest<Machine>("IndependentScopedInventoryStore", checking: Set(Machine.Property.allCases), deadlock: nil)
        let concrete = try request.checkReport(maximumStates: 500)
        let first = try request.checkReport(initial: [start], maximumStates: 500, plan: cold)
        let second = try request.checkReport(initial: [start], maximumStates: 500, plan: warm)
        guard case .exhausted(let full) = concrete.outcome,
              case .exhausted(let built) = first.outcome,
              case .exhausted(let reused) = second.outcome else {
            Issue.record("All three searches must exhaust")
            return
        }
        let projected = try Set(full.states.map(cold.key))
        let builtKeys = try Set(built.states.map(cold.key))
        let reusedKeys = try Set(reused.states.map(warm.key))
        #expect(projected == builtKeys)
        #expect(reusedKeys == builtKeys)

        let checked = try await #check(IndependentScopedInventoryStore.self)
        #expect(checked.claims["bothGranted"] == .reached)
        #expect(checked.claims["anyDenied"] == .notReached)
        let witness = try #require(checked.witnesses["bothGranted"])
        let turns = witness.steps.compactMap(\.turn)
        let replies = turns.flatMap(\.events.delivered).filter { $0.sender == "first" || $0.sender == "second" }
        #expect(Set(replies.map(\.receiver)) == ["checkout", "warehouse"])
        #expect(replies.count == 2 && replies.allSatisfy { $0.arguments == [.bool(true)] })
        let property = try #require(Machine.Property.allCases.firstIndex {
            Machine.formalPropertyNames[$0] == "bothGranted"
        })
        try start.verify(turns, property: property)
    }

    @Test("A shared observable inventory retains the reply distinction in its union and reaches a double grant")
    func sharedObservableScope() async throws {
        typealias Machine = ObservableInventoryStore.Machine
        let start = try Machine.makeMachine()
        let nodes = try start.topology([start.snapshot], selection: Set(Array(Machine.Property.allCases).indices), prefix: "")
        let plan = try LinkedSearch(nodes)
        #expect(plan.analyses == 1 && plan.discoveryStates == 3)
        #expect(plan.roles.map(\.operations) == [["remove", "reserve"]])
        #expect(plan.roles.map(\.states) == [3])
        #expect(plan.roles.map(\.edges) == [12])
        #expect(plan.roles.map(\.classes) == [3])
        #expect(plan.roles.first?.fallback == "no equivalent states")
        #expect(Machine.capacities == [2, 2])

        let checked = try await #check(ObservableInventoryStore.self, claims: \.bothWin, \.checkoutWins, \.warehouseWins)
        let witness = try #require(checked.witnesses["bothWin"])
        #expect(checked.claims["bothWin"] == .reached)
        let turns = witness.steps.compactMap(\.turn)
        let delivered = turns.flatMap(\.events.delivered)
        #expect(delivered.filter { $0.receiver == "inventory" }.map(\.effect) == ["remove", "reserve"])
        let replies = delivered.filter { $0.sender == "inventory" }
        #expect(replies.map(\.receiver) == ["warehouse", "checkout"])
        #expect(replies.map(\.arguments) == [[.bool(true)], [.bool(true)]])
        let property = try #require(Machine.Property.allCases.firstIndex { Machine.formalPropertyNames[$0] == "bothWin" })
        try start.verify(turns, property: property)
    }

}
