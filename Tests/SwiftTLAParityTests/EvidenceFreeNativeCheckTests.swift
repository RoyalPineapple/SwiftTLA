import PortTestScope
import UpstreamPorts
import Testing
import SwiftTLA
@testable import UpstreamParity
import Foundation

@Suite(PublishedPortsScope())
struct EvidenceFreeNativeCheckTests {
    /// The evidence run is the witness: it reaches its counts through the evidence writer's capture,
    /// the plain check through the scenario's `runValidation` with no observer work.
    private func expectSameResult<Scenario: ModelValidationScenario>(_ scenario: Scenario) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rendered = try renderCorpusValidation(scenario)
        let witness = try NativeValidationRunner.run(scenario: scenario, caseID: scenario.name,
            rendered: rendered, maximumStates: 1_000, to: directory)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("machine.bin.gz").path))
        let checked = try NativeValidationRunner.check(scenario: scenario, rendered: rendered, maximumStates: 1_000)
        let report = checked.report
        #expect(report.states > 0 && report.edges > 0, "\(scenario.name)")
        #expect(report.initialStates == witness.initialStates, "\(scenario.name)")
        #expect(report.states == witness.states, "\(scenario.name)")
        #expect(report.edges == witness.edges, "\(scenario.name)")
        #expect(report.graphComplete && witness.graphComplete, "\(scenario.name)")
        #expect(report.properties == witness.properties, "\(scenario.name)")
        #expect(report.deadlock == witness.deadlock, "\(scenario.name)")
        #expect(report.postcondition == witness.postcondition, "\(scenario.name)")
        #expect(report.initialEvaluationFailure == witness.initialEvaluationFailure, "\(scenario.name)")
    }

    @Test("a check without evidence finds the evidence run's states, edges and safety verdicts")
    func matchesEvidenceForSafetyChecks() throws {
        let scenarios = try ConfiguredCounter.Machine.validationScenarios()
        #expect(!scenarios.isEmpty)
        for scenario in scenarios { try expectSameResult(scenario) }
    }

    @Test("a check without evidence retains the graph its temporal checks need and agrees with the evidence run")
    func matchesEvidenceForTemporalChecks() throws {
        let scenarios = try ScopedTemporalClaims.Machine.validationScenarios()
        #expect(!scenarios.isEmpty)
        for scenario in scenarios {
            #expect(!scenario.checking.properties.isEmpty)
            try expectSameResult(scenario)
        }
    }

    @Test("a check without evidence reports the evidence run's postcondition verdicts")
    func matchesEvidenceForPostconditions() throws {
        let scenarios = try CheckingPostconditionModel.Machine.validationScenarios()
        #expect(scenarios.count == 2)
        for scenario in scenarios { try expectSameResult(scenario) }
    }

    @Test("a decisive scenario is refused rather than checked by another search")
    func refusesDecisiveScenario() throws {
        let scenario = try DieHardestChecks.mcDieHardest
        #expect(scenario.checkingMode == .decisiveCounterexample)
        #expect(throws: NativeValidationRunnerError.self) {
            try NativeValidationRunner.check(scenario: scenario, maximumStates: 100_000)
        }
    }
}
