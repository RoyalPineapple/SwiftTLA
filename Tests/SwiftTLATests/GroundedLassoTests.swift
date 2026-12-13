import SwiftTLA
import Testing
import UpstreamParity

struct GroundedLassoTests {
    @Test("Native and exported witnesses retain the fair non-stuttering closing invocation")
    func replaysPrefixAndRejectsCrossedClosingArgument() throws {
        typealias Machine = GroundedLasso.Machine
        let scenario = Machine.ValidationScenario.run("groundedCycle", checking: [.Escapes], deadlock: nil)
        let report = try scenario.checkReport(maximumStates: 4)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected an exhaustive liveness result")
            return
        }
        let analysis = try #require(graph.temporalResults[.Escapes])
        #expect(analysis.status == .violated)
        #expect(analysis.reason == .violatingFairLasso)
        #expect(report.propertyResults[.Escapes]?.observed == .violated)

        let witness = try #require(analysis.witness)
        #expect(witness.prefix.map(\.state.phase) == [0, 1])
        #expect(witness.prefixActions == [.enter])
        #expect(witness.cycle.map(\.state.phase) == [1, 2, 1])
        #expect(witness.cycleActions == [.move(from: 1), .move(from: 2)])
        #expect((witness.prefix + witness.cycle).allSatisfy { $0.state.phase != 3 })

        var replay = try Machine.makeMachine()
        let scope = try #require(try replay.fairnessConditions().first)
        #expect(!scope.isStrong)
        #expect(replay.snapshot == witness.prefix.first)
        for (action, state) in zip(witness.prefixActions, witness.prefix.dropFirst()) {
            try replay.send(#require(action))
            #expect(replay.snapshot == state)
        }
        let loopEntry = replay.snapshot
        let wrong: GroundedLasso.Action = .move(from: 1)
        let closing: GroundedLasso.Action = .move(from: 2)
        for (action, state) in zip(witness.cycleActions, witness.cycle.dropFirst()) {
            let action = try #require(action)
            let before = replay.snapshot
            #expect(try replay.isEnabled(action))
            #expect(try scope.matches(action))
            if action == closing {
                let actual = try replay.formalCall(for: action)
                let mutant = try replay.formalCall(for: wrong)
                #expect(actual.name == mutant.name)
                #expect(actual.arguments == [.int(2)] && mutant.arguments == [.int(1)])
                #expect(try replay.successor(for: wrong, matching: state) == nil)
                #expect(try replay.isEnabled(.escape))
            }
            try replay.send(action)
            #expect(replay.snapshot == state)
            #expect(replay.state.phase != before.state.phase)
            #expect(try scope.changes?(before, state) == true)
        }
        #expect(replay.snapshot == loopEntry)

        let rendered = try compiledFixture(GroundedLasso.self, in: "GroundedLassoFixtures.swift").render(validation: scenario)
        let parity = try NativeScenarioRun(scenario, rendered: rendered, maximumStates: 4)
        let exported = try #require(parity.native.graph)
        guard case .violated(let trace)? = parity.native.checks.properties["Escapes"] else {
            Issue.record("Expected a complete exported temporal counterexample")
            return
        }
        try trace.validate(in: exported.graph)
        let last = try #require(trace.steps.last)
        let penultimate = try #require(trace.steps.dropLast().last)
        let wrongLabel = try #require(rendered.actions.first { $0.sourceName == "move" && $0.arguments == [.int(1)] }).renderedName
        #expect(last.action != wrongLabel)
        let forged = GraphTrace(id: "wrong-argument-at-closure", steps: Array(trace.steps.dropLast()) + [
            .init(state: last.state, action: wrongLabel)
        ], cycleStartIndex: trace.cycleStartIndex)
        #expect(throws: GraphRunError.traceEdgeMissing(.init(source: penultimate.state, action: wrongLabel, target: last.state))) {
            try forged.validate(in: exported.graph)
        }
    }
}
