import Testing
import UpstreamParity
@testable import SwiftTLA

/// A generated scenario must select the same search whether its type is known or only its protocol is.
struct ScenarioDispatchAgreementTests {
    private struct Capture: Equatable {
        var levels: [Int?] = []
        var hasIdentity: [Bool] = []
        var states = 0
        var edges = 0

        mutating func record<Machine: StateMachine>(_ observation: MachineValidationObservation<Machine>) {
            guard case .state = observation.event else { return }
            levels.append(observation.checkingLevel)
            hasIdentity.append(observation.identity != nil)
        }
    }

    private typealias ViewRun = ViewLassoCounter.Machine.ValidationScenario

    private func capture<Scenario: ModelValidationScenario>(generic scenario: Scenario) throws -> Capture {
        var result = Capture()
        let summary = try scenario.captureValidation(initialMachines: scenario.initialMachines(), maximumStates: 4,
            checking: scenario.checking, stopOnViolation: false, stopOnReachability: false, fairness: []) { result.record($0) }
        result.states = summary.states
        result.edges = summary.edges
        return result
    }

    private func capture(concrete scenario: ViewRun) throws -> Capture {
        var result = Capture()
        let summary = try scenario.captureValidation(initialMachines: scenario.initialMachines(), maximumStates: 4,
            checking: scenario.checking, stopOnViolation: false, stopOnReachability: false, fairness: []) { result.record($0) }
        result.states = summary.states
        result.edges = summary.edges
        return result
    }

    @Test("Generic and concrete captures keep the selected VIEW, its identity and the checker's levels")
    func capturesSelectedView() throws {
        let merged = ViewRun.run("merged", checking: [], deadlock: nil, view: .phaseOnly)
        let distinct = ViewRun.run("distinct", checking: [], deadlock: nil, view: .includingHistory)
        let complete = ViewRun.run("complete", checking: [], deadlock: nil)
        let expected: [(run: ViewRun, usesView: Bool, capture: Capture)] = [
            (merged, true, .init(levels: [1, 2], hasIdentity: [true, true], states: 2, edges: 2)),
            (distinct, true, .init(levels: [1, 2, 3], hasIdentity: [true, true, true], states: 3, edges: 2)),
            (complete, false, .init(levels: [1, 2, 3], hasIdentity: [false, false, false], states: 3, edges: 2))
        ]
        for (run, usesView, result) in expected {
            #expect(run.usesView == usesView)
            #expect(try capture(concrete: run) == result)
            #expect(try capture(generic: run) == result)
        }
    }

    private func startedRun<Scenario: ModelValidationScenario>(
        generic scenario: Scenario
    ) throws -> MachineValidationSummary<Scenario.Property> {
        try scenario.runValidation(initialOutcomes: scenario.initialOutcomes(), maximumStates: 4,
            checking: scenario.checking, stopOnViolation: false, stopOnReachability: false, fairness: []) { _ in }
    }

    @Test("A failed start stays in the outcome and its valid sibling is searched under the selected identity")
    func retainsFailedStart() throws {
        typealias Run = ViewedPartialStart.Machine.ValidationScenario
        let merged = try #require(ViewedPartialStart.Machine.validationScenarios().first)
        let complete = Run.run("complete", checking: [], deadlock: nil)
        for (run, states, edges) in [(merged, 1, 1), (complete, 3, 2)] {
            #expect(throws: NativeMachineEvaluationError.divisionByZero) { try run.initialMachines() }
            let concrete = try run.runValidation(initialOutcomes: run.initialOutcomes(), maximumStates: 4,
                checking: run.checking, stopOnViolation: false, stopOnReachability: false, fairness: []) { _ in }
            let generic = try startedRun(generic: run)
            for summary in [concrete, generic] {
                #expect(summary.initialStates == 1)
                #expect(summary.states == states && summary.edges == edges)
                #expect(summary.firstEvaluationFailure == .divisionByZero)
                #expect(summary.completion == .evaluationFailure(.divisionByZero))
            }
        }
    }

    @Test("A model without a VIEW reports an initial failure that leaves no state")
    func reportsFailureOnlyStart() throws {
        let scenario = try #require(CheckedAdditionPrefixInitialModel.scenarios().first)
        let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [3, Int.max])
        #expect(!scenario.usesView)
        #expect(throws: overflow) { try scenario.initialMachines() }
        let summary = try startedRun(generic: scenario)
        #expect(summary.initialStates == 0 && summary.states == 0 && summary.edges == 0)
        #expect(summary.completion == .evaluationFailure(overflow))
    }

    private func strongDropConditions<Scenario: ModelValidationScenario>(
        generic scenario: Scenario, on machine: Scenario.Machine, dropping action: Scenario.Machine.Action
    ) throws -> Int {
        try scenario.fairnessConditions(on: machine).filter { $0.isStrong && $0.matches(action) }.count
    }

    @Test("Generic and concrete callers use the selected fairness profile and the model's own rules without one")
    func selectsFairness() throws {
        typealias Run = FairGroup.Machine.ValidationScenario
        let configuration = try FairGroup.Configuration(seats: [1, 2])
        let machine = try FairGroup.Machine.makeMachine(configuration: configuration)
        let base = Run.run("base", configuration: configuration, checking: [])
        let reduced = Run.run("reduced", configuration: configuration, checking: [], fairness: .onlyTake)
        for (run, name, count) in [(base, nil, 1), (reduced, "onlyTake", 0)] as [(Run, String?, Int)] {
            #expect(run.selectedFairnessProfileName == name)
            let concrete = try run.fairnessConditions(on: machine).filter { $0.isStrong && $0.matches(.drop(seat: 1)) }
            #expect(concrete.count == count)
            #expect(try strongDropConditions(generic: run, on: machine, dropping: .drop(seat: 1)) == count)
        }

        // This model declares one weak rule and no profile.
        let undeclared = ViewRun.run("base", checking: [], deadlock: nil)
        let conditions = try undeclared.fairnessConditions(on: ViewLassoCounter.Machine.makeMachine())
        #expect(undeclared.selectedFairnessProfileName == nil)
        #expect(conditions.map(\.isStrong) == [false])
    }

    private func postcondition<Scenario: ModelValidationScenario>(generic scenario: Scenario) throws -> Bool? {
        try scenario.postconditionSatisfied(after: startedRun(generic: scenario))
    }

    @Test("Only a selected postcondition returns a verdict")
    func selectsPostcondition() throws {
        typealias Run = CheckingPostconditionModel.Machine.ValidationScenario
        let complete = Run.run("complete", checking: [], deadlock: nil, postcondition: .expectedDiameter)
        let rejected = Run.run("rejected", checking: [], deadlock: nil, postcondition: .rejectedDiameter)
        let unselected = Run.run("unselected", checking: [], deadlock: nil)
        #expect(try postcondition(generic: complete) == true)
        #expect(try postcondition(generic: rejected) == false)
        #expect(try postcondition(generic: unselected) == nil)
        #expect(unselected.postconditionName == nil && unselected.postconditionExpectation == nil)

        let undeclared = ViewRun.run("complete", checking: [], deadlock: nil)
        #expect(try postcondition(generic: undeclared) == nil)
        #expect(undeclared.postconditionName == nil && undeclared.postconditionExpectation == nil)
    }
}
