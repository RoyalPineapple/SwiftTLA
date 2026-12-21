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

    @Test @MainActor func actionModelsUseEveryInitialAlternativeAndNoUnselectedPredicates() throws {
        for (id, states) in [
            ("independent-atomic-steps", [3]), ("record-union-ordering", [12]),
            ("record-union-field-domains", [8]), ("record-union-sentinel", [6]),
            ("unselected-predicates", [1]), ("nonempty-subset-selection", [6, 14])
        ] {
            let scenarios = try #require(try modelValidationScenarios(for: id))
            try #require(scenarios.count == states.count)
            for (scenario, count) in zip(scenarios, states) {
                let rendered = try renderCorpusValidation(scenario)
                #expect(rendered is CheckedGraphSpecification)
                let run = try NativeScenarioRun(scenario, rendered: rendered, maximumStates: count)
                try run.validateExpectations()
                #expect(run.native.graph?.graph.states.count == count)
                if id == "unselected-predicates" { #expect(!rendered.tlaBundle.cfg.contains("Undefined")) }
            }
        }
    }

    @Test func eachDictionaryScenarioBindsItsOwnValuesAndActionDomain() throws {
        let scenarios = try #require(try modelValidationScenarios(for: "configured-dictionary-values"))
        try #require(scenarios.count == 4)
        var batch = CorpusRenderBatch()
        for (scenario, jugs) in zip(scenarios, [[], [], ["small"], ["big", "small"]]) {
            let rendered = try batch.render(scenario)
            #expect(rendered is CheckedGraphSpecification)
            #expect(rendered.tlaBundle.cfg.contains("CONSTANT capacity <- __SwiftTLASetting1"))
            #expect(rendered.actions.map(\.arguments) == jugs.map { [TLAValue.string($0)] })
            let run = try NativeScenarioRun(scenario, rendered: rendered, maximumStates: 1)
            try run.validateExpectations()
            if !jugs.isEmpty { #expect(run.native.graph?.graph.states.count == 1) }
        }
    }

    @Test func graphFailuresUseTheActualNegatedOperatorName() throws {
        let graph = try CheckedGraphSpecification(file: projectURL("Tests/GateTests/Models/EdgeBound.swift").path, declaration: "EdgeBound")
        let name = graph.violationOperator(for: "canReachTwo")
        #expect(name == "canReachTwo_unreached")
        #expect(graph.tlaBundle.cfg.contains("INVARIANT \(name)\n"))
        #expect(graph.tlaBundle.cfg.contains("INVARIANT canReachFour_unreached\n"))
        #expect(graph.tlaBundle.cfg.contains("CHECK_DEADLOCK TRUE"))
        let one = try graph.tlaBundle(checking: ["canReachTwo"], checkDeadlock: false)
        #expect(!one.cfg.contains("canReachFour"))
    }

    @Test func aFormalOnlySequenceDomainCannotBeEnumeratedAsAGraph() throws {
        let file = projectURL("Examples/Sources/UpstreamPorts/LoopInvariance/SumSequence.swift")
        #expect(throws: EvidenceFormatError.invalidField(record: "SumSequenceModel", field: "TLC cannot enumerate an unbounded initial domain")) {
            try CheckedGraphSpecification(file: file.path, declaration: "SumSequenceModel")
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
