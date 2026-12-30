@testable import CheckFixtures
import Foundation
import SwiftTLA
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
        let request = CheckRequest<QueryPanel.Interleaving>("pulse-enabledness",
            checking: [.tracksSite, .pulseStaysEnabled, .observedSilent])
        let report = try capture(request, in: "../CheckFixtures/TurnEnablednessFixtures.swift", property: "pulseStaysEnabled")
        #expect(report.properties == ["tracksSite": .satisfied, "pulseStaysEnabled": .satisfied, "observedSilent": .reached])
        #expect(report.deadlock == .satisfied)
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
