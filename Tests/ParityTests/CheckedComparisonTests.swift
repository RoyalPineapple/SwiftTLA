import Foundation
import SwiftTLA
import struct SwiftTLACheckedModel.ComparisonArtifact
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

    @Test func onlyTheArtifactPairedWithThisOwnerCanDriveComparison() throws {
        let input = try #require(ActionReferencesModel._comparisonInput)
        #expect(!input.path.hasPrefix("/"))
        let inputs = try CorpusRenderBatch().comparisonInputs()
        #expect(inputs[input.path] == input.digest)
        let source = URL(fileURLWithPath: input.path)
        let original = try ComparisonArtifact.read(input, declaration: "ActionReferencesModel",
                                                   file: "ValidationModels/ActionReferencesModel.swift")
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let file = directory.appendingPathComponent(source.lastPathComponent)
        try manager.copyItem(at: source, to: file)
        for name in original.outputs.keys {
            let item = directory.appendingPathComponent(name)
            try manager.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: source.deletingLastPathComponent().appendingPathComponent(name), to: item)
        }
        func read(_ name: String = "ActionReferencesModel", fileName: String = "ActionReferencesModel") throws -> ComparisonArtifact {
            try ComparisonArtifact.read((file.lastPathComponent, input.digest), declaration: name,
                                        file: "ValidationModels/\(fileName).swift", root: file.deletingLastPathComponent())
        }
        let checked = try read()
        #expect(checked.digest == ActionReferencesModel._swiftTLADeclaration?.digest)
        #expect(checked.inputs.count == 64)
        for (name, source) in [("StringLiteralModel", "ActionReferencesModel"), ("ActionReferencesModel", "StringLiteralModel")] {
            do {
                _ = try read(name, fileName: source)
                Issue.record("Accepted a different registration")
            } catch let error as CompilationDiagnostic {
                #expect(error.code == .unknownReference)
            }
        }
        let other = try Data(contentsOf: URL(fileURLWithPath: #require(StringLiteralModel._comparisonInput).path))
        func rejectChanges(to item: URL) throws {
            let bytes = try Data(contentsOf: item)
            for replacement: Data? in [bytes + Data([32]), other, nil] {
                if let replacement {
                    try replacement.write(to: item)
                } else {
                    try manager.removeItem(at: item)
                }
                do {
                    _ = try read()
                    Issue.record("A missing or changed file reused the compiled identity")
                } catch let error as CompilationDiagnostic {
                    #expect(error.code == .compilationIdentityMismatch)
                }
            }
            try bytes.write(to: item)
        }
        try rejectChanges(to: file)
        let names = try #require(checked.outputs.keys.first { $0.hasSuffix(".names.json") })
        try rejectChanges(to: directory.appendingPathComponent(names))
        _ = try read()
    }
}
