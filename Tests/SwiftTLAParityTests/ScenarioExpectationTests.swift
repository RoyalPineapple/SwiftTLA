import PortTestScope
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct ScenarioExpectationTests {
    @Test("scenario admission requires complete agreeing checks and declared expectations")
    func validatesIndependentResults() throws {
        for scenario in try ConfiguredCounter.Machine.validationScenarios() {
            let run = try NativeScenarioRun(scenario, maximumStates: 10)
            if case .counterexample = run.native {
                let deadlock = try #require(run.native.checks.deadlock)
                let comparison = PropertyComparison(caseID: scenario.name, check: .deadlock, status: .exact,
                    swiftResult: deadlock, tlcResult: deadlock)
                try run.validateCounterexample(comparison)
                #expect(run.native.graph == nil)
                #expect(throws: EvidenceFormatError.self) {
                    try run.validateComparison(.init(differences: []), checks: [comparison])
                }
                #expect(throws: ScenarioExpectationError.self) {
                    try run.validateCounterexample(.init(caseID: scenario.name, check: .deadlock,
                        status: .unavailable, swiftResult: deadlock, tlcResult: .unavailable))
                }
                continue
            }
            var checks = run.native.checks.properties.map { name, result in
                PropertyComparison(caseID: scenario.name, check: .property(name), status: .exact,
                    swiftResult: result, tlcResult: result)
            }
            let deadlock = try #require(run.native.checks.deadlock)
            checks.append(.init(caseID: scenario.name, check: .deadlock, status: .exact,
                swiftResult: deadlock, tlcResult: deadlock))
            try run.validateComparison(.init(differences: []), checks: checks)
            #expect(throws: EvidenceFormatError.self) {
                try run.validateComparison(.init(differences: []), checks: Array(checks.dropLast()))
            }
            #expect(throws: EvidenceFormatError.self) {
                try run.validateComparison(.init(differences: []), checks: checks + [checks[0]])
            }
            #expect(throws: ScenarioExpectationError.self) {
                try run.validateComparison(.init(differences: [.completion(tlc: false, swift: true)]), checks: checks)
            }
            for status in [PropertyComparisonStatus.unavailable, .propertyOutcomeDifference, .graphDifference] {
                var changed = checks
                changed[0] = .init(caseID: scenario.name, check: checks[0].check, status: status,
                    swiftResult: checks[0].swiftResult, tlcResult: checks[0].tlcResult)
                #expect(throws: ScenarioExpectationError.self) {
                    try run.validateComparison(.init(differences: []), checks: changed)
                }
            }
            checks[checks.count - 1] = .init(caseID: scenario.name, check: .deadlock, status: .exact,
                swiftResult: deadlock, tlcResult: .unavailable)
            #expect(throws: ScenarioExpectationError.self) {
                try run.validateComparison(.init(differences: []), checks: checks)
            }
        }
    }

    @Test("expected failures change only the validation verdict")
    func distinguishesExpectedDeadlock() throws {
        let scenarios = try DeadlockScenarios.Machine.validationScenarios()
        let unexpected = try NativeScenarioRun(scenarios[0], rendered: compiledFixture(DeadlockScenarios.self, in: "ScenarioValidationFixtures.swift").render(validation: scenarios[0]), maximumStates: 1)
        let expected = try NativeScenarioRun(scenarios[1], rendered: compiledFixture(DeadlockScenarios.self, in: "ScenarioValidationFixtures.swift").render(validation: scenarios[1]), maximumStates: 1)
        #expect(unexpected.native.graph == expected.native.graph)
        #expect(unexpected.native.checks == expected.native.checks)
        #expect(unexpected.expectations.isEmpty)
        #expect(throws: ScenarioExpectationError.self) { try unexpected.validateExpectations() }
        try expected.validateExpectations()
    }

    @Test("scenario validation rejects omitted checks")
    func rejectsMissingExpectations() throws {
        let original = try #require(ConfiguredCounter.Machine.validationScenarios().first)
        #expect(throws: EvidenceFormatError.invalidField(record: original.name, field: "scenario check coverage")) {
            try NativeScenarioRun(IncompleteCounterScenario(original: original), maximumStates: 10)
        }
    }

    @Test("expected temporal outcomes leave initialization, transitions, fairness, and results unchanged")
    func expectationsPreserveFairBehavior() throws {
        let original = try #require(WeaklyFairConfiguredProcessMachine.Machine.validationScenarios()
            .first { $0.configuration.nodes == [1] && $0.behavior == .specification })
        let changed = WeaklyFairConfiguredProcessMachine.Machine.ValidationScenario(
            name: original.name, displayName: original.displayName, configuration: original.configuration,
            interactions: original.interactions,
            checking: original.checking, checkingMode: original.checkingMode, behavior: original.behavior,
            selectedSymmetry: original.selectedSymmetry,
            selectedFairnessProfile: original.selectedFairnessProfile,
            selectedFairnessProfileName: original.selectedFairnessProfileName,
            selectedView: original.selectedView,
            selectedPostcondition: original.selectedPostcondition,
            postconditionName: original.postconditionName,
            postconditionExpectation: original.postconditionExpectation,
            expectations: [.AllVisited: .violated], deadlockExpectation: original.deadlockExpectation)
        #expect(try Set(original.initialMachines().map(\.snapshot)) == Set(changed.initialMachines().map(\.snapshot)))
        let originalRun = try NativeScenarioRun(original, maximumStates: 10)
        let changedRun = try NativeScenarioRun(changed, maximumStates: 10)
        #expect(originalRun.native.graph == changedRun.native.graph)
        #expect(originalRun.native.checks == changedRun.native.checks)
        #expect(originalRun.native.checks.properties["AllVisited"] == .satisfied)
        #expect(originalRun.native.checks.deadlock == .satisfied)
        let originalBundle = try compiledFixture(WeaklyFairConfiguredProcessMachine.self, in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredProcesses.swift").render(validation: original).tlaBundle
        let changedBundle = try compiledFixture(WeaklyFairConfiguredProcessMachine.self, in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredProcesses.swift").render(validation: changed).tlaBundle
        #expect(originalBundle.tla == changedBundle.tla)
        #expect(originalBundle.cfg == changedBundle.cfg)
        #expect(originalBundle.tla.contains("WF_<<selected, pc>>(visit(_process))"))
        try originalRun.validateExpectations()
        #expect(throws: ScenarioExpectationError.unexpectedOutcome(
            check: .property("AllVisited"), expected: .violated, actual: .satisfied)) {
            try changedRun.validateExpectations()
        }
    }

    @Test("explicit exhaustive Counter exploration retains every result independently of decisive checking")
    func derivesCompleteCounterEvidence() throws {
        for scenario in try ConfiguredCounter.Machine.validationScenarios() {
            let run = try NativeScenarioRun(scenario, maximumStates: 10)
            let exhaustive = try NativeModelRun(scenario.explore(maximumStates: 10), rendered: renderCorpusValidation(scenario))
            try run.validateExpectations()
            #expect(run.name == scenario.name)
            #expect(exhaustive.graph.isComparable)
            #expect(exhaustive.graph.graph.states.count == scenario.configuration.limit + 1)
            #expect(Set(exhaustive.checks.properties.keys) == exhaustive.rendered.checkNames)
            #expect(run.expectations["__pcal_assert_0"] == .satisfied)
            #expect(exhaustive.checks.properties["__pcal_assert_0"] == .satisfied)
            guard case .reached(let witness) = exhaustive.checks.properties["AtLimit"] else {
                Issue.record("Missing Counter reachability witness")
                continue
            }
            #expect(witness.steps.count == scenario.configuration.limit + 1)
            if scenario.configuration.stopAtLimit {
                #expect(run.native.checks.deadlock == .satisfied)
            } else {
                guard case .violated(let deadlock) = exhaustive.checks.deadlock else {
                    Issue.record("Missing expected deadlock witness")
                    continue
                }
                try deadlock.validate(in: exhaustive.graph.graph)
                #expect(run.native.graph == nil)
                #expect(run.native.checks.properties["AtLimit"] == .unavailable)
                #expect(deadlock.steps.count == scenario.configuration.limit + 1)
            }
        }
    }

    @Test("expected failures do not suppress incomplete exploration")
    func rejectsIncompleteExpectedFailure() throws {
        let scenario = try #require(ConfiguredCounter.Machine.validationScenarios().last)
        #expect(throws: ExplorationError.stateLimitExceeded(2)) {
            try NativeScenarioRun(scenario, maximumStates: 2)
        }
    }
}
