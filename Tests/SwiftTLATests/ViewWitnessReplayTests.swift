import Testing
@testable import SwiftTLA

struct ViewWitnessReplayTests {
    private typealias Run = ViewLassoCounter.Machine.ValidationScenario

    @Test("a quotient cycle cannot claim that a terminal concrete arrival repeats the start")
    func redirectedEdgeDoesNotProduceAFairLasso() throws {
        let run = Run.run("phaseOnly", checking: [.reachesEnd], deadlock: nil, view: .phaseOnly)
        let report = try run.checkReport(maximumStates: 4)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the two-representative search to exhaust")
            return
        }

        var concrete = try ViewLassoCounter.Machine.makeMachine()
        let first = concrete.snapshot
        try concrete.send(.advance)
        let middle = concrete.snapshot
        let projectedClosingEdge = try #require(graph.transitions[middle]?.first)
        #expect(projectedClosingEdge.action == .advance)
        #expect(projectedClosingEdge.target == first)
        #expect(try concrete.successor(for: projectedClosingEdge.action, matching: first) == nil)
        try concrete.send(projectedClosingEdge.action)
        #expect(concrete.state.phase == first.state.phase)
        #expect(concrete.state.history == 2)
        #expect(concrete.snapshot != projectedClosingEdge.target)
        #expect(try !concrete.isEnabled(.advance))
        #expect(try concrete.successors().isEmpty)

        let temporal = try #require(graph.temporalResults[.reachesEnd])
        #expect(temporal.status == .unavailable)
        #expect(temporal.reason == .viewOmittedSnapshots)
        #expect(temporal.witness == nil)
        #expect(report.searchIdentity == .view)
        #expect(report.propertyResults[.reachesEnd]?.observed == nil)
        #expect(report.propertyResults[.reachesEnd]?.expected == .satisfied)
        #expect(report.selectionSummary == .undetermined)
        #expect(!report.description.contains("Repeat forever"))
    }

    @Test("complete and injective VIEW searches still establish progress")
    func concreteProgressIsPreserved() throws {
        let views: [Run.View?] = [nil, .includingHistory]
        for view in views {
            let run = Run.run("reachEnd", checking: [.reachesEnd], deadlock: nil, view: view)
            let graph = try run.explore(maximumStates: 4)
            #expect(graph.initialStates.count == 1)
            #expect(graph.transitions.count == 3)
            #expect(graph.temporalResults[.reachesEnd]?.status == .satisfied)
        }
    }

    @Test("an exact stuttering counterexample remains available with a merged VIEW")
    func concreteCounterexampleIsPreserved() throws {
        let run = Run.run("mayStutter", checking: [.reachesEnd], deadlock: nil,
            behavior: .initialAndNext, view: .phaseOnly)
        let initial = try ViewLassoCounter.Machine.makeMachine().snapshot
        let graph = try run.explore(maximumStates: 4)
        let temporal = try #require(graph.temporalResults[.reachesEnd])
        let witness = try #require(temporal.witness)
        #expect(temporal.status == .violated)
        #expect(witness.prefix == [initial])
        #expect(witness.cycle == [initial, initial])
        #expect(witness.cycleActions == [nil])
    }

    @Test("a fair concrete cycle remains replayable alongside a VIEW redirect", arguments: [false, true])
    func fairCycleReplaysAcrossClosingEdge(usesView: Bool) throws {
        typealias Machine = RepeatableViewedCycle.Machine
        let run = Machine.ValidationScenario.run("repeat", checking: [.reachesEnd], deadlock: nil,
            view: usesView ? .phaseOnly : nil)
        let report = try run.checkReport(maximumStates: 4)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected an exhausted graph with a temporal result")
            return
        }

        let initial = try Machine.makeMachine()
        var terminal = initial
        try terminal.send(.advance)
        let middle = terminal.snapshot
        try terminal.send(.abandon)
        #expect(terminal.state.phase == initial.state.phase)
        #expect(terminal.state.history == 2)
        #expect(try terminal.successors().isEmpty)
        let redirected = try #require(graph.transitions[middle]?.first { $0.action == .abandon })
        #expect(redirected.target == (usesView ? initial.snapshot : terminal.snapshot))
        #expect(report.searchIdentity == (usesView ? .view : .fullSnapshot))
        #expect(graph.transitions.count == (usesView ? 2 : 3))

        let result = try #require(graph.temporalResults[.reachesEnd])
        #expect(result.status == .violated)
        #expect(result.reason == .violatingFairLasso)
        #expect(report.propertyResults[.reachesEnd]?.observed == .violated)
        #expect(report.selectionSummary == .failed)
        #expect(report.effectiveFairness?.map(\.isStrong) == [false])
        #expect(report.description.contains("Repeat forever"))
        let steps = report.description.split(separator: "\n").filter { $0.contains("[snapshot ") }
        try #require(steps.count == 4)
        #expect(steps[0].hasSuffix("[snapshot 0]"))
        #expect(steps[1].hasSuffix("[snapshot 0]"))
        #expect(steps[2].hasSuffix("[snapshot 1]"))
        #expect(steps[3].hasSuffix("[snapshot 0]"))

        let witness = try #require(result.witness)
        #expect(witness.prefix == [initial.snapshot])
        #expect(witness.prefixActions.isEmpty)
        #expect(witness.cycle == [initial.snapshot, middle, initial.snapshot])
        #expect(witness.cycleActions == [.advance, .advance])

        var replay = initial
        for _ in 0..<2 {
            for (action, target) in zip(witness.cycleActions, witness.cycle.dropFirst()) {
                let action = try #require(action)
                let before = replay.snapshot
                #expect(try replay.isEnabled(action))
                try replay.send(action)
                #expect(replay.snapshot == target)
                #expect(replay.state.history != before.state.history)
            }
            #expect(replay.snapshot == initial.snapshot)
        }
    }

    @Test("a VIEW merging two initial snapshots leaves a temporal result undetermined")
    func initialSnapshotOmissionIsDetectedWithoutAnyRedirectedEdge() throws {
        typealias Machine = ViewLassoCounter.Machine
        let run = Run.run("starts", checking: [.reachesEnd], deadlock: nil,
            behavior: .initialAndNext, view: .phaseOnly)
        let start = try Machine.makeMachine()
        var terminal = start
        try terminal.send(.advance)
        try terminal.send(.advance)
        #expect(start.state.phase == terminal.state.phase)

        for (second, status) in [(terminal, TemporalAnalysisStatus.satisfied), (start, .unavailable)] {
            let initial = [terminal, second]
            let result = try ReachabilityGraph<Machine>.check(initialMachines: initial, maximumStates: 4,
                checking: run.checking, behavior: run.behavior, fairness: nil) { checking, stop, goal, fairness, emit in
                    try run.runValidation(initialMachines: initial, maximumStates: 4, checking: checking,
                        stopOnViolation: stop, stopOnReachability: goal, fairness: fairness, emit: emit)
                }
            guard case .exhausted(let graph) = result else {
                Issue.record("Expected the retained terminal representative to exhaust")
                continue
            }
            #expect(graph.initialStates == [terminal.snapshot])
            #expect(graph.transitions[terminal.snapshot]?.isEmpty == true)
            #expect(graph.temporalResults[.reachesEnd]?.status == status)
        }
    }
}
