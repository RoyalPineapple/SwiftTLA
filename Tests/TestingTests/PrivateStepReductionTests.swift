@testable import SwiftTLA
import SwiftTLATesting
import Testing

/// A linked member with a process of its own is reduced like any other member. Its steps that send nothing are left
/// out of its classes, and every trace is still a run of the model itself.
struct PrivateStepReductionTests {
    @Test("A member's step that sends nothing joins the states before and after it, with the verdict of the full search")
    func kitchenStartsCooking() async throws {
        let reduced = try await #check(PrepCounter.self)
        let concrete = try await #check(PrepCounter.self, maximumStates: 100_000)
        #expect(reduced.outcome == .held)
        #expect(reduced.claims == concrete.claims)
        #expect(reduced.claims["threeServed"] == .reached)
        let kitchen = try #require(reduced.linkedRoles?.first { $0.name == "kitchen" })
        #expect(kitchen.fallback == nil)
        #expect(kitchen.classes < kitchen.states)
        let explored = try #require(reduced.exploredKeys)
        let full = try #require(concrete.distinctStates)
        #expect(explored < full)
        #expect(reduced.recovery == nil)
        #expect(reduced.replayedLinkedWitnesses == true)
    }

    @Test("The witness shows the kitchen's own steps, so it is a run of the model itself")
    func witnessTakesHiddenSteps() async throws {
        let reduced = try await #check(PrepCounter.self)
        let witness = try #require(reduced.witnesses["threeServed"])
        let actions = witness.steps.compactMap(\.action)
        #expect(actions.contains { $0.contains("prepare") })
        #expect(reduced.replayedLinkedWitnesses == true)
    }

    /// The search over classes against the full graph, without the search's own bookkeeping: every state of the
    /// full search, grouped by the classes, gives exactly the keys the search over classes reached.
    @Test("The search over classes reaches exactly the classes of the full search's states")
    func sameClassesAsFullSearch() throws {
        typealias Machine = PrepCounter.Machine
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let request = CheckRequest<Machine>("PrepCounter", checking: Set(Machine.Property.allCases), deadlock: nil)
        guard case .exhausted(let full) = try request.checkReport(maximumStates: 100_000).outcome else {
            Issue.record("The full search must close")
            return
        }
        let nodes = try root.topology(starts.map(\.snapshot), selection: Set(Machine.Property.allCases.indices), prefix: "")
        let plan = try LinkedSearch(nodes)
        #expect(plan.hidesSteps)
        guard case .exhausted(let reduced) = try request.checkReport(initial: starts, maximumStates: 100_000, plan: plan).outcome
        else {
            Issue.record("The search over classes must close")
            return
        }
        #expect(full.states.count == 108)
        #expect(try Set(full.states.map(plan.key)).count == 76)
        #expect(try Set(full.states.map(plan.key)) == Set(reduced.states.map(plan.key)))
    }
}
