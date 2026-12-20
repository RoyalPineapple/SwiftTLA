import PortTestScope
import PortRegistry
import UpstreamPorts
import Foundation
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct CigaretteSmokersCorpusGraphTests {
    @Test("each smoker can start and the dealer can make each configured offer")
    func checksConfiguredOffers() throws {
        let scenarios = CigaretteSmokersChecks.scenarios.map(\.request)
        #expect(Set(scenarios.map(\.name)) == ["CigaretteSmokers", "APCigaretteSmokers", "TwoIngredients"])
        for scenario in scenarios {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let report = try NativeValidationRunner.run(
                scenario: scenario, caseID: scenario.name, maximumStates: 100, to: directory)
            #expect(report.graphComplete)
            let count = scenario.name == "TwoIngredients" ? 2 : 3
            #expect(report.initialStates == count)
            #expect(report.states == 2 * count)
            #expect(report.edges == count + count * count)
            #expect(report.properties["TypeOK"] == .satisfied)
            #expect(report.properties["AtMostOne"] == .satisfied)
            #expect(report.deadlock == .satisfied)
        }
    }
}
