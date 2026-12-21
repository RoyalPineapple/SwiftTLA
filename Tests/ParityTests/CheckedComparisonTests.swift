import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing
@testable import UpstreamParity

struct CheckedComparisonTests {
    @Test func registeredComparisonsUseTheCheckedModuleAndTheSelectedNativeMachine() throws {
        for (id, states, labels) in [("action-references", 3, ["Advance(1)", "Advance(2)", "Stay"]), ("string-literals", 2, ["Escape", "Reset"])] {
            let scenarios = try #require(try modelValidationScenarios(for: id))
            let scenario = try #require(scenarios.first)
            let rendered = try renderCorpusValidation(scenario)
            #expect(rendered is CheckedGraphSpecification)
            #expect(rendered.compiledValidation?.model.value == scenario.compilationIdentity)
            #expect(rendered.actions.map(\.sourceInvocationName) == labels)
            #expect(rendered.tlaBundle.cfg.contains("CHECK_DEADLOCK TRUE"))
            let graph = try rendered.tlaBundle(checking: [], checkDeadlock: false)
            #expect(graph.cfg.contains("INVARIANT TypeOK"))
            #expect(!graph.cfg.contains("PROPERTY "))
            #expect(graph.tla == rendered.tlaBundle.tla)
            let run = try NativeScenarioRun(scenario, rendered: rendered, maximumStates: states)
            try run.validateExpectations()
            #expect(run.native.graph?.graph.states.count == states)
        }
    }

    @Test func anEditedActionCannotReuseTheNativeMachinesIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let path = "Sources/UpstreamParity/ValidationModels/ActionReferencesModel.swift"
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try String(contentsOf: projectURL(path), encoding: .utf8)
        try source.write(to: file, atomically: true, encoding: .utf8)
        let scenarios = try #require(try modelValidationScenarios(for: "action-references"))
        let scenario = try #require(scenarios.first)
        var batch = CorpusRenderBatch(root: root)
        _ = try batch.render(scenario)
        try source.replacingOccurrences(of: "count = amount", with: "count = amount + 1")
            .write(to: file, atomically: true, encoding: .utf8)
        do {
            _ = try batch.render(scenario)
            Issue.record("The changed action passed the source identity check")
        } catch let error as CompilationDiagnostic {
            #expect(error.code == .compilationIdentityMismatch)
        }
    }
}
