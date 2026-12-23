import Testing
import SwiftTLA

@Suite struct NativeReachabilityTests {
    @Test("Exploration distinguishes control locations and retains every choice")
    func completeExecutionState() throws {
        let initial = try BranchingControl.Machine.makeMachine()
        let entered = try #require(try initial.successors(for: .enter).first)
        #expect(initial.state == entered.state)
        #expect(initial.snapshot != entered.snapshot)
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 10)
        #expect(graph.initialStates == [initial.snapshot])
        let initialEdges = try #require(graph.transitions[initial.snapshot])
        #expect(initialEdges.count == 1)
        #expect(initialEdges.first?.target == entered.snapshot)
        let choices = try #require(graph.transitions[entered.snapshot])
        #expect(Set(choices.map { $0.target.state.value }) == [1, 2])
        #expect(choices.allSatisfy { $0.action == .choose })
        #expect(graph.transitions.count == 4)
        var application = initial
        try application.step(.enter)
        #expect(application.state == entered.state)
        #expect(application.snapshot == entered.snapshot)
        #expect(throws: GeneratedMachineError.ambiguousAction) { try application.step(.choose) }
        #expect(application.snapshot == entered.snapshot)

        var pending = [initial]
        var visited: Set<BranchingControl.Machine.Snapshot> = []
        while let machine = pending.popLast() {
            guard visited.insert(machine.snapshot).inserted else { continue }
            let edges = try #require(graph.transitions[machine.snapshot])
            #expect(Set(try machine.enabledActions()) == Set(edges.map(\.action)))
            for action: BranchingControl.Action in [.enter, .choose, .Terminating] {
                let successors = try machine.successors(for: action)
                let targets = edges.filter { $0.action == action }.map(\.target)
                #expect(Set(successors.map(\.snapshot)) == Set(targets))
                #expect(successors.count == targets.count)
                #expect(try machine.isEnabled(action) == !successors.isEmpty)
                var dispatched = machine
                switch successors.count {
                case 0:
                    let reason = action == .Terminating ? "The process has not finished" : "The process is not at this step"
                    #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: reason)) { try dispatched.step(action) }
                    #expect(dispatched.snapshot == machine.snapshot)
                case 1:
                    let transitionBefore = dispatched.state
                    try dispatched.step(action)
                    #expect(transitionBefore == machine.state)
                    #expect(dispatched.state == successors[0].state)
                    #expect(dispatched.snapshot == successors[0].snapshot)
                default:
                    #expect(throws: GeneratedMachineError.ambiguousAction) { try dispatched.step(action) }
                    #expect(dispatched.snapshot == machine.snapshot)
                }
                pending.append(contentsOf: successors)
            }
        }
        #expect(visited == Set(graph.transitions.keys))
    }

    @Test("Safety checking retains the complete graph and a native counterexample")
    func invariantCounterexample() throws {
        let graph = try ReachabilityGraph(initialMachines: BranchingControl.Machine.initialMachines(), maximumStates: 10)
        let failure = try #require(graph.safetyViolations.first)
        #expect(graph.safetyViolations.count == 1)
        #expect(failure.value == [.invariant(.AtMostOne)])
        #expect(failure.key.state.value == 2)
        #expect(graph.transitions.count == 4)
        let trace = try graph.trace(to: failure.key)
        #expect(trace.map { $0.state.state.value } == [0, 0, 2])
        #expect(trace.map(\.action) == [nil, .enter, .choose])
        let terminalStates = graph.transitions.filter { $0.value.contains { $0.action == .Terminating } }
        #expect(terminalStates.count == 2)
        for (state, successors) in terminalStates {
            #expect(successors.count == 1)
            #expect(successors.first?.target == state)
        }
        #expect(!graph.safetyViolations.values.joined().contains(.deadlock))
    }

    @Test("Replay follows the recorded choice and checks the starting control location")
    func replaysBranchingWitness() throws {
        let start = try BranchingControl.Machine.makeMachine()
        let before = start.snapshot
        guard case .counterexample(let witness) = try start.check(
            properties: [.AtMostOne], checkDeadlock: false, maximumStates: 10
        ) else {
            Issue.record("Expected the choice of two to violate AtMostOne")
            return
        }
        let failed = try start.replay(witness)
        #expect(failed.state.value == 2)
        #expect(failed.snapshot == witness.trace.last?.state)
        #expect(start.snapshot == before)

        var entered = start
        try entered.step(.enter)
        #expect(entered.state == start.state)
        #expect(throws: ExplorationError.replayMismatch(step: 0)) { try entered.replay(witness) }

        guard case .counterexample(let initialViolation) = try failed.check(
            properties: [.AtMostOne], checkDeadlock: false, maximumStates: 1
        ) else {
            Issue.record("Expected an initial violation at the failing snapshot")
            return
        }
        #expect(initialViolation.trace.count == 1)
        #expect(try failed.replay(initialViolation).snapshot == failed.snapshot)
    }

    @Test("An unfinished blocked machine is a deadlock with an initial-state trace")
    func blockedControlIsDeadlocked() throws {
        var initial = try BlockedControl.Machine.makeMachine()
        let snapshot = initial.snapshot
        #expect(try initial.successors(for: .wait).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "value == 1 does not hold")) { try initial.step(.wait) }
        #expect(initial.snapshot == snapshot)
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 10)
        #expect(graph.safetyViolations[initial.snapshot] == [.deadlock])
        let trace = try graph.trace(to: initial.snapshot)
        #expect(trace.count == 1)
        #expect(trace.first?.state == initial.snapshot)
        #expect(trace.first?.action == nil)
    }

    @Test("False generated assumptions reject exploration")
    func rejectsFalseAssumptions() throws {
        #expect(throws: ExplorationError.assumptionViolated) {
            try ReachabilityGraph(initialMachines: InvalidAssumption.Machine.initialMachines(), maximumStates: 10)
        }
    }

    @Test("An incomplete exploration never returns a graph")
    func rejectsIncompleteExploration() throws {
        let initial = try BranchingControl.Machine.makeMachine()
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 1)
        }
        #expect(throws: ExplorationError.invalidStateLimit(0)) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 0)
        }
        #expect(throws: ExplorationError.noInitialStates) {
            try ReachabilityGraph<BranchingControl.Machine>(initialMachines: [], maximumStates: 10)
        }
    }
}
