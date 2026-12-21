import PortTestScope
import SwiftTLA
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct CheckedRegistrationTests {
    @Test("every registered scenario exports its selected checks without running TLC")
    @MainActor func allScenarios() throws {
        var batch = CorpusRenderBatch()
        let scenarios = try modelValidationScenarios()
        try #require(!PortCatalog.current.models.isEmpty)
        try #require(!scenarios.isEmpty)
        for (id, scenario) in scenarios {
            do {
                let rendered = try batch.renderChecked(scenario)
                try rendered.tlaBundle.validateDeclaredClosure()
                #expect(rendered.compiledValidation?.name == scenario.name, "\(id)")
                #expect(rendered.compiledValidation?.model.value == scenario.compilationIdentity, "\(id)")
                let coverage = try ScenarioCheckCoverage(scenario)
                #expect(rendered.checkNames == Set(coverage.selectedProperties), "\(id)")
                #expect(!rendered.tlaBundle.cfg.contains("give a value"), "\(id)")
            } catch {
                Issue.record(error, "Checking \(id)")
            }
        }
    }
}
