import Testing
@testable import SwiftTLA

/// Order matters in exactly two places: `CHOOSE` must give TLC's member, and a seeded simulation must see the same
/// candidate list every time. Swift gives each `Set` instance its own iteration order, so these tests build the same
/// set many ways and expect one answer.
struct CanonicalOrderTests {
    /// The same four members, inserted in different orders and into storage of different capacities.
    static func instances() -> [Set<Int>] {
        let orders: [[Int]] = [[2, 3, 5, 9], [9, 5, 3, 2], [5, 9, 2, 3], [3, 2, 9, 5]]
        return orders.flatMap { order -> [Set<Int>] in
            [1, 4, 64, 1024].map { capacity in
                var members = Set<Int>(minimumCapacity: capacity)
                for member in order { members.insert(member) }
                return members
            }
        }
    }

    @Test("CHOOSE gives TLC's member however the Swift set stores its members")
    func chooseIsCanonical() throws {
        for members in Self.instances() {
            let graph = try StructCanonicalChoice.Machine.ValidationScenario.run("choice",
                configuration: .init(members: members), checking: []).explore(maximumStates: 10)
            let chosen = graph.transitions.values.flatMap { $0 }.map { $0.target.state.chosen }
            #expect(chosen == [3])
        }
    }

    @Test("a simulation sees the same candidate order for every instance of a set")
    func simulationCandidatesAreCanonical() throws {
        for members in Self.instances() {
            let scenario = StructCanonicalPick.Machine.ValidationScenario.run("pick",
                configuration: .init(members: members), checking: [])
            var first = FirstCandidateGenerator()
            var last = LastCandidateGenerator()
            #expect(try pickedValue(scenario.simulate(maximumDepth: 1, using: &first)) == 2)
            #expect(try pickedValue(scenario.simulate(maximumDepth: 1, using: &last)) == 9)
        }
    }

    private func pickedValue(_ result: NativeSimulationResult<StructCanonicalPick.Machine>) -> Int? {
        guard case .inconclusive(let trace, _) = result else { return nil }
        return trace.last?.state.state.picked
    }
}
