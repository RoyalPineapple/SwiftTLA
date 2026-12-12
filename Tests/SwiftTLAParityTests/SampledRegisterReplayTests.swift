import Foundation
import SwiftTLA
import SwiftTLAMacros
import Testing
import UpstreamParity

@TLAModel
enum SampledRegisterProbeCounter {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case left
        case right
        case fail
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SampledRegisterProbeCounter") { state, scope in
            let inspections = scope.checkingRegister(as: Int.self, initial: 0)
            Do(Action.left, when: state.count == 0) { state.count.set(1) }
            Do(Action.right, when: state.count == 0) { state.count.set(2) }
            Do(Action.fail, when: state.count > 0 && state.count < 3) { state.count.set(3) }

            // Either order rejects the first probe and admits the second. The rejected probe
            // increments the register without becoming a sampled step.
            ActionConstraint(on: state.count) { before, _ in
                before > 0 || (inspections.set(inspections + 1) && inspections == 2)
            }
            let BelowThree = Invariant("BelowThree") { state.count < 3 }
            Validation("registerProbe") {}.checking(only: [BelowThree]).checkingDeadlock(false)
                .simulating(traces: 1, maximumDepth: 2).expect(BelowThree, .violated)
        }
    }
}

struct SampledRegisterReplayTests {
    private struct Sample: Decodable {
        struct Step: Decodable {
            struct Action: Decodable { let name: String }
            let action: Action?
            let state: [String: TLAValue]
        }

        let kind: String
        let property: String
        let steps: [Step]
    }

    @Test("sampled replay retains a witness whose selected action required a rejected checking-register probe")
    func replaysStatefulRejectedProbe() throws {
        typealias Model = SampledRegisterProbeCounter
        let scenario = try #require(try Model.Machine.validationScenarios().first)
        var generator = SystemRandomNumberGenerator()
        let observed = try scenario.simulationReport(using: &generator)
        guard case .counterexample(let witness) = observed.outcome else {
            Issue.record("Expected the boundary invariant failure")
            return
        }
        try #require(observed.exclusions.actionCandidates == 1)
        #expect(witness.violations == [.invariant(.BelowThree)])
        let selected = try #require(witness.trace.dropFirst().first?.action)
        try #require([Model.Action.left, .right].contains(selected))
        #expect(witness.trace.map(\.state.state.count) == [0, selected == .left ? 1 : 2, 3])

        let start = try #require(try scenario.initialMachines().first)
        var context = CheckingContext(registers: try start.initialCheckingRegisters())
        try context.advanceLevel()
        let first = try #require(try start.successors(for: selected, checking: &context).first)
        try #require(try !start.satisfiesActionConstraint(to: first, checking: &context))
        #expect(context.registers.inspections == 1)

        let rendered = try compiledFixture(Model.self, in: "SampledRegisterReplayTests.swift").render(validation: scenario)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let caseID = "sampled-register-probe"
        let report = try NativeValidationRunner.run(scenario: scenario, caseID: caseID, rendered: rendered,
            maximumStates: 10, to: directory)
        let lines = try Data(contentsOf: directory.appendingPathComponent("sampled-traces.jsonl")).split(separator: 0x0A)
        try #require(lines.count == 1)
        let sample = try JSONDecoder().decode(Sample.self, from: Data(lines[0]))
        try #require(sample.kind == "violation" && sample.property == "BelowThree" && sample.steps.count == 3)
        let retainedAction = try #require(sample.steps[1].action?.name)
        try #require(["left", "right"].contains(retainedAction))
        #expect(sample.steps.map(\.state["count"]) == [.int(0), .int(retainedAction == "left" ? 1 : 2), .int(3)])
        try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: caseID, report: report, in: directory)
    }
}
