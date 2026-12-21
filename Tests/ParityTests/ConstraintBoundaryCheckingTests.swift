import Testing
@testable import SwiftTLA
@testable import UpstreamParity

struct ConstraintBoundaryCheckingTests {
    @Test("canonical export rejects reachability witnesses outside its constrained graph")
    func rejectsExcludedReachabilityTarget() throws {
        let graph = try ReachabilityGraph(initialMachines: ConstraintReachabilityCounter.Machine.initialMachines(), maximumStates: 10)
        let targets = try #require(graph.reachabilityTargets[.excluded])
        #expect(targets.count == 1)
        let target = try #require(targets.first)
        #expect(target.state.count == 2)
        #expect(graph.transitions[target] == nil)
        #expect(try graph.trace(to: target).map { $0.state.state.count } == [0, 1, 2])
        var machine = try ConstraintReachabilityCounter.Machine.makeMachine()
        try machine.step(.advance)
        try machine.step(.advance)
        #expect(try graph.formalProjection(of: target) == machine.formalProjection(of: machine.snapshot))
        #expect(throws: EvidenceFormatError.invalidField(record: "ConstraintReachabilityCounter",
            field: "constraint-boundary counterexamples require evidence beyond the constrained graph")) {
            try NativeModelRun(graph, rendered: checkedFixture(ConstraintReachabilityCounter.Machine.self, in: "ConstraintBoundaryFixtures.swift"))
        }
    }

    @Test("constraints restrict exploration, not application transitions or deadlock enabledness")
    func boundaryIsNotADeadlock() throws {
        let configuration = ConstraintBoundaryCounter.Configuration(safetyLimit: 3)
        var machine = try ConstraintBoundaryCounter.Machine.makeMachine(configuration: configuration)
        try machine.step(.advance)
        #expect(try machine.isEnabled(.advance))
        try machine.step(.advance)
        #expect(machine.state.count == 2)
        #expect(try !machine.satisfiesStateConstraint())

        let graph = try ReachabilityGraph(initialMachines: ConstraintBoundaryCounter.Machine.initialMachines(configuration: configuration),
            maximumStates: 10)
        #expect(Set(graph.transitions.keys.map { $0.state.count }) == [0, 1])
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.deadlockedStates.isEmpty)
        #expect(graph.transitions.values.flatMap { $0 }.count == 1)
    }

    @Test("invariants still check excluded successor states and retain their full native trace")
    func boundaryViolationRetainsTrace() throws {
        let configuration = ConstraintBoundaryCounter.Configuration(safetyLimit: 2)
        let graph = try ReachabilityGraph(initialMachines: ConstraintBoundaryCounter.Machine.initialMachines(configuration: configuration),
            maximumStates: 10)
        let boundary = try #require(graph.safetyViolations.keys.first)
        #expect(graph.safetyViolations[boundary] == [.invariant(.Bounded)])
        #expect(boundary.state.count == 2)
        #expect(graph.transitions[boundary] == nil)
        #expect(try graph.trace(to: boundary).map { $0.state.state.count } == [0, 1, 2])
        #expect(graph.safetyViolations.count == 1)
        var machine = try ConstraintBoundaryCounter.Machine.makeMachine(configuration: configuration)
        #expect(try graph.formalProjection(of: machine.snapshot) == machine.formalProjection(of: machine.snapshot))
        try machine.step(.advance)
        try machine.step(.advance)
        #expect(try graph.formalProjection(of: boundary) == machine.formalProjection(of: machine.snapshot))
        try machine.step(.advance)
        #expect(machine.state.count == 3)
        #expect(throws: ExplorationError.traceTargetNotReachable) { try graph.formalProjection(of: machine.snapshot) }
        #expect(throws: ExplorationError.traceTargetNotReachable) { try graph.trace(to: machine.snapshot) }
        #expect(throws: EvidenceFormatError.invalidField(record: "ConstraintBoundaryCounter",
            field: "constraint-boundary counterexamples require evidence beyond the constrained graph")) {
            let scenario = CheckRequest<ConstraintBoundaryCounter.Machine>("Boundary", configuration: configuration, checking: [.Bounded])
            _ = try NativeModelRun(graph, rendered: checkedFixture(scenario, in: "ConstraintBoundaryFixtures.swift"))
        }
    }

    @Test("excluded initial states retain initial invariant witnesses without entering the graph")
    func initialConstraintRetainsSafetyChecks() throws {
        let initial = try ConstraintInitialCounter.Machine.initialMachines()
        #expect(initial.count == 3)
        let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 10)
        #expect(Set(graph.initialStates.map { $0.state.count }) == [0, 1])
        #expect(Set(graph.transitions.keys.map { $0.state.count }) == [0, 1])
        let boundary = try #require(graph.safetyViolations.keys.first)
        #expect(boundary.state.count == 2)
        #expect(graph.safetyViolations[boundary] == [.invariant(.Bounded)])
        #expect(try graph.trace(to: boundary).map { $0.state.state.count } == [2])
        #expect(throws: EvidenceFormatError.self) {
            try NativeModelRun(graph, rendered: checkedFixture(ConstraintInitialCounter.Machine.self, in: "ConstraintBoundaryFixtures.swift"))
        }
    }
}
