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
        let scenarios = try ConfiguredCounter.scenarios()
        #expect(!scenarios.isEmpty)
        for scenario in scenarios { try expectSameResult(scenario) }
    }

    @Test("a check without evidence retains the graph its temporal checks need and agrees with the evidence run")
    func matchesEvidenceForTemporalChecks() throws {
        let scenarios = try ScopedTemporalClaims.scenarios()
        #expect(!scenarios.isEmpty)
        for scenario in scenarios {
            #expect(!scenario.checking.properties.isEmpty)
            try expectSameResult(scenario)
        }
    }

    @Test("a check without evidence reports the evidence run's postcondition verdicts")
    func matchesEvidenceForPostconditions() throws {
        let scenarios = CheckingPostconditionModel.scenarios()
        #expect(scenarios.count == 2)
        for (scenario, diameter) in zip(scenarios, [3, 4]) {
            try expectSameResult(scenario)
            let name = try #require(scenario.postconditionName)
            let rendered = try renderCorpusValidation(scenario)
            let cfg = try #require(rendered.tlaBundle.root.cfg)
            #expect(rendered.postconditionName == name)
            #expect(cfg.contains("CHECK_DEADLOCK FALSE"))
            let postconditions = cfg.split(separator: "\n").filter { $0.hasPrefix("POSTCONDITION ") }.map(String.init)
            #expect(postconditions == ["POSTCONDITION \(name)"])
            let operatorLine = try #require(rendered.tlaBundle.tla.split(separator: "\n")
                .first { $0.hasPrefix("\(name) == ") })
            #expect(operatorLine.contains(#"TLCGet("stats").diameter = "# + String(diameter)))
        }

        typealias Scenario = CheckingPostconditionModel.Machine.ValidationScenario
        let omitted = Scenario.run("Complete", checking: [], deadlock: nil)
        let report = try omitted.checkReport(maximumStates: 3)
        #expect(report.postconditionResult == nil)
        let rendered = try renderCorpusValidation(omitted)
        let cfg = try #require(rendered.tlaBundle.root.cfg)
        #expect(rendered.postconditionName == nil)
        #expect(!cfg.contains("POSTCONDITION "))
        #expect(Scenario.run("Default", checking: []).checking.checkDeadlock)
        let selected = try #require(scenarios.first)
        let receipt = try renderCorpusValidation(selected)
        #expect(throws: EvidenceFormatError.self) {
            try renderCorpusValidation(omitted, rendered: receipt)
        }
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
