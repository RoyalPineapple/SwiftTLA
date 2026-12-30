@testable import CheckFixtures
import Foundation
import SwiftTLA
import SwiftTLAExport
import Testing
import UpstreamParity

struct EnablednessPartitionTLCTests {
    @Test("The initially selected obligation sees Finish become disabled on the second move",
          .enabled(if: pinnedTLCIsInstalled))
    func finishBecomesDisabled() throws {
        let request = CheckRequest<EnablednessCounter>("finish-enabledness",
            checking: [.Available, .Progress], expectingViolations: [.KeepsFinish], deadlock: nil)
        let report = try capture(request, in: "StructEnablednessFixtures.swift", property: "KeepsFinish", violations: ["KeepsFinish"])
        #expect(report.properties == ["Available": .satisfied, "Progress": .satisfied, "KeepsFinish": .violated])
    }

    @Test("The owned pulse stays enabled through the silent turn and the observation",
          .enabled(if: pinnedTLCIsInstalled))
    func ownedPulseStaysEnabled() throws {
        let request = CheckRequest<_CheckedSubject<QueryPanel>>("pulse-enabledness",
            checking: [.tracksSite, .pulseStaysEnabled, .observedSilent])
        let report = try capture(request, in: "../CheckFixtures/TurnEnablednessFixtures.swift", property: "pulseStaysEnabled")
        #expect(report.properties == ["tracksSite": .satisfied, "pulseStaysEnabled": .satisfied, "observedSilent": .reached])
        #expect(report.deadlock == .satisfied)
    }

    @Test("Stock TLC checks the ordinary configurations and the separate reachability search",
          .enabled(if: pinnedTLCIsInstalled))
    func ordinaryConfigurations() throws {
        func fixture(_ file: String, named name: String) throws -> ExportedModule {
            let checked = try checkedFixture(file)
            let model = try #require(checked.models.first { $0.name.swift == name })
            return try model.exported()
        }
        let leaf = try fixture("StructEnablednessFixtures.swift", named: "EnablednessCounter")
        let failure = try pinnedTLCRun(modules: [("EnablednessCounter", leaf.tla)], root: "EnablednessCounter",
            cfg: leaf.configuration, id: "ordinary-finish")
        try #require(failure.outcome == .safetyViolation, "\(failure.output)")
        #expect(failure.output.contains("Action property KeepsFinish is violated."))

        let panel = try fixture("../CheckFixtures/TurnEnablednessFixtures.swift", named: "QueryPanel")
        let complete = try pinnedTLCRun(modules: [("QueryPanel", panel.tla)], root: "QueryPanel",
            cfg: panel.configuration, id: "ordinary-pulse")
        try #require(complete.outcome == .completed, "\(complete.output)")
        let goal = try #require(panel.reachability["observedSilent"])
        let reached = try pinnedTLCRun(modules: [("QueryPanel", panel.tla)], root: "QueryPanel",
            cfg: goal, id: "ordinary-pulse-reach")
        try #require(reached.outcome == .safetyViolation, "\(reached.output)")
        #expect(reached.output.contains("Invariant observedSilent_unreached is violated."))
    }

    @Test("An initial choice keeps both branches of the step obligation")
    func choiceRemainsConditional() throws {
        let model = try checkedModel(source: """
            @TLAModel struct MovingStart {
                private(set) var value: Int = #anyOf(0...1)
                @Action mutating func flip() { value = 1 - value }
                @Temporal var direction: TemporalProperty {
                    .conditional(value == 0,
                        then: .alwaysStep(on: value) { old, new in old < new },
                        else: .alwaysStep(on: value) { old, new in old > new })
                }
            }
            """, declaration: "MovingStart")
        let module = try model.exported()
        #expect(module.tla.contains("IF value = 0 THEN []["))
        #expect(module.tla.contains("ELSE []["))
    }

    private func capture<Scenario: ModelValidationScenario>(
        _ request: Scenario, in file: String, property: String, violations: Set<String> = []
    ) throws -> NativeValidationReport {
        let rendered = try checkedScenario(request, in: file)
        let obligations = try #require(try rendered.temporalObligationBundles(checking: property))
        #expect(obligations.count == 2)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        return try expectCompleteConfiguredTLCMatch(scenario: request, caseID: request.name, rendered: rendered,
            maximumStates: 8, in: directory, violations: violations).nativeReport
    }
}
