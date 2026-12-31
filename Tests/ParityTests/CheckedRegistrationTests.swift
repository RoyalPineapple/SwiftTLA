import struct SwiftTLACheckedModel.ComparisonArtifact
import UpstreamPorts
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
                let rendered = try batch.render(scenario)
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

extension CheckedRegistrationTests {
    @Test func theRefinementAndTargetShareTheSameCheckedInputs() throws {
        let split = try ComparisonArtifact.read(#require(SplitCounter._comparisonInput), declaration: "SplitCounter",
                                                 file: "SpecificationRefinement/SplitCounter.swift")
        let atomic = try ComparisonArtifact.read(#require(AtomicCounter._comparisonInput), declaration: "AtomicCounter",
                                                  file: "SpecificationRefinement/AtomicCounter.swift")
        #expect(split.inputs == atomic.inputs)
        #expect(split.digest != atomic.digest)
        let imported = try #require(atomic.outputs["abstract.tla"])
        #expect(split.outputs["abstract.tla"] == imported)
        let scenarios = try #require(try modelValidationScenarios(for: "specification-refinement-bad"))
        let scenario = try #require(scenarios.first)
        var batch = CorpusRenderBatch()
        let rendered = try batch.render(scenario)
        #expect(rendered.tlaBundle.imports.contains { $0.name == "abstract" })
    }
}
