import Foundation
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

extension CheckedRegistrationTests {
    @Test func aReplacedTargetOrLibraryCannotReuseTheRecordedMachine() throws {
        let catalog = PortCatalog.current
        let inputs = try #require(catalog.sources)
        let base = URL(fileURLWithPath: catalog.modelDirectory)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = scratch.appendingPathComponent(catalog.modelDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let root = "SpecificationRefinement/SplitCounter.swift"
        let target = "SpecificationRefinement/AtomicCounter.swift"
        let copies = [root, target] + inputs.shared + inputs.libraries.values.flatMap { $0 }
        for path in copies {
            let file = directory.appendingPathComponent(path).standardizedFileURL
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: base.appendingPathComponent(path).standardizedFileURL, to: file)
        }
        let scenarios = try #require(try modelValidationScenarios(for: "specification-refinement-bad"))
        let scenario = try #require(scenarios.first)
        var batch = CorpusRenderBatch(root: scratch)
        let original = try batch.renderChecked(scenario)
        #expect(original.tlaBundle.imports.contains { $0.name == "abstract" })
        for path in copies {
            let file = directory.appendingPathComponent(path).standardizedFileURL
            let bytes = try Data(contentsOf: file)
            try (bytes + Data("\n// stale".utf8)).write(to: file)
            do {
                _ = try batch.renderChecked(scenario)
                Issue.record("Accepted a change to \(path)")
            } catch let error as CompilationDiagnostic {
                #expect(error.code == .compilationIdentityMismatch)
            }
            try bytes.write(to: file)
        }
    }
}
