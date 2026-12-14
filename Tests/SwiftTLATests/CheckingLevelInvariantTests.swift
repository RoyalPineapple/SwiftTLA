import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct CheckingLevelInvariantTests {
    // A state is checked when it is first found, at the level it is found at, as TLC does. Reaching it
    // again along a longer behaviour does not check it again, also for an invariant that reads the level.
    @Test("A state that passed as an initial state is not checked again when it is reached at a later level")
    func doesNotRecheckAnInitialSnapshotReachedAtALaterLevel() throws {
        let initial = try CheckingLevelInvariantModel.Machine.makeMachine()
        var otherInitial = initial
        try otherInitial.send(.advance)
        try otherInitial.send(.advance)
        #expect(try otherInitial.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try otherInitial.violatedInvariants(atLevel: 3) == [.BeforeThirdState])

        let result = try ReachabilityGraph.check(initialMachines: [initial, otherInitial], maximumStates: 3,
            checking: .init(properties: [.BeforeThirdState], checkDeadlock: false))
        guard case .exhausted = result else {
            Issue.record("The state was checked at level 1 only; found \(result)")
            return
        }
    }

    @Test("Native invariant evaluation uses the discovered state's BFS level")
    func evaluatesDiscoveredLevel() throws {
        let initial = try CheckingLevelInvariantModel.Machine.makeMachine()
        #expect(try initial.violatedInvariants(atLevel: 1).isEmpty)
        var failures: [Int] = []
        let result = try MachineValidator.run(
            initialMachines: [initial], maximumStates: 3,
            checking: .init(properties: [.BeforeThirdState], checkDeadlock: false),
            stopOnViolation: false
        ) { event in
            if case .invariantFailure(_, let snapshot, _, _) = event {
                failures.append(snapshot.state.value)
            }
        }
        #expect(result.completion == .exhausted)
        #expect(result.states == 3)
        #expect(failures == [2])
    }

    @Test("Retained native graphs report the same level-dependent violation")
    func graphUsesDiscoveredLevel() throws {
        let initial = try CheckingLevelInvariantModel.Machine.makeMachine()
        let graph = try ReachabilityGraph(
            initialMachines: [initial], maximumStates: 3,
            checking: .init(properties: [.BeforeThirdState], checkDeadlock: false)
        )
        #expect(graph.transitions.count == 3)
        #expect(graph.safetyViolations.count == 1)
        #expect(graph.safetyViolations.first?.key.state.value == 2)
        #expect(graph.safetyViolations.first?.value == [.invariant(.BeforeThirdState)])
    }
}
