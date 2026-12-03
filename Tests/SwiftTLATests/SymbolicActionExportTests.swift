import Foundation
import UpstreamParity
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAPlugin
@testable import SwiftTLANativeCompiler

struct SymbolicActionExportTests {
    @Test("The source compiler regenerates both configured Dijkstra exports")
    func compilerRendersConfiguredPopulations() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/UpstreamParity/Examples/dijkstra-mutex/DijkstraMutex.swift")
        let compiled = try CompiledModel(source: String(contentsOf: source, encoding: .utf8), declarationNamed: "DijkstraMutexModel")
        let scenarios = try DijkstraMutexModel.validationScenarios()
        try #require(Set(scenarios.map(\.name)) == ["Safety4Processors", "Liveness3Processors"])
        for scenario in scenarios {
            let expected = try scenario.render()
            let output = try compiled.render(validation: scenario.name)
            #expect(output.tlaBundle.root == expected.tlaBundle.root)
            #expect(output.tlaBundle.imports == expected.tlaBundle.imports)
            #expect(output.tlaBundle.provenance == expected.tlaBundle.provenance)
            #expect(output.actions == expected.actions)
        }
    }

    @Test("configured action domains export symbolic quantifiers and concrete invocation metadata")
    func exportsConfiguredDomain() throws {
        let reference = ParameterReference(name: "limit")
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("select", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .integerRange(.int(1), .parameter(reference)), generatedSwiftType: "Int"),
                ActionBinding(name: "other", domain: .integerRange(.int(1), .variable("member")), generatedSwiftType: "Int")
            ])
        ])
        spec.parameters = [.init(reference: reference, swiftType: "Int", domain: .integerRange(.int(0), .int(3)))]
        spec.fairness = [.weakFairnessEachActionGroup(["select"])]
        let compilation = try spec.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let action = try #require(program.behavior.actions.first)
        let member = try #require(program.binderNames[action.bindings[0].binder])
        let other = try #require(program.binderNames[action.bindings[1].binder])
        let parameter = try #require(program.layout.parameters.first)
        let limit = try #require(program.binderNames[parameter.binder])
        let module = try program.renderModule()
        #expect(module.symbolicActions == [action.id])
        #expect(module.renderedActions.isEmpty)
        #expect(module.renderedModuleSource.contains("Next == (\\E \(member) \\in 1..\(limit): (\\E \(other) \\in 1..\(member): select(\(member), \(other))))"))
        let fairness = try #require(module.renderedModuleSource.split(separator: "\n").first { $0.contains("WF_") })
        #expect(fairness.contains("\\A \(member) \\in 1..\(limit)"))
        #expect(fairness.contains("(\\E \(other) \\in 1..\(member): select(\(member), \(other)))"))
        #expect(!module.renderedModuleSource.contains("select__"))
        #expect(throws: CompilationDiagnostic.self) { try compilation.render() }

        var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "Configured", program: program))
        let generated = try emitter.exportDeclarations().members.map(\.description).joined(separator: "\n")
        #expect(generated.contains("configuration.`limit`"))
        #expect(generated.contains("_actions.append(RenderedAction"))
        #expect(generated.contains("FormalActionCall(name:"))
        #expect(generated.contains("arguments: _arguments"))
        #expect(!generated.contains(".compile("))
        #expect(!generated.contains("CompiledEvaluator"))
    }

    @Test("export metadata rejects domains that read machine state")
    func rejectsStateDependentMetadata() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(1)))], actions: [
            ("select", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .integerRange(.int(1), .variable("value")), generatedSwiftType: "Int")
            ])
        ])
        do {
            _ = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
            Issue.record("A mutable action domain was accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedGeneratedValueShape)
            #expect(diagnostic.stage == .lowering)
            #expect(diagnostic.path == "actions.select.bindings.member.domain")
            #expect(diagnostic.expected == "an immutable domain independent of machine state")
            #expect(diagnostic.actual == "stateVariable")
        }
    }

    @Test("per-instance fairness rejects mutable populations before rendering")
    func rejectsMutableFairnessDomain() throws {
        var spec = canonicalTestSpec(variables: [("value", .value(.int(1)))], actions: [
            ("select", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .integerRange(.int(1), .variable("value")), generatedSwiftType: "Int")
            ])
        ])
        for fairness in [FairnessCondition.weakFairnessEachAction("select"), .strongFairnessEachAction("select")] {
            spec.fairness = [fairness]
            do {
                _ = try spec.compile()
                Issue.record("Mutable fairness population was accepted")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.stage == .lowering)
                #expect(diagnostic.expected == "immutable per-instance fairness domains")
            }
        }
    }

    @Test("grouped fairness rejects actions with different process populations")
    func rejectsMismatchedFairnessPopulations() throws {
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("first", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .setLiteral([.int(0)]), generatedSwiftType: "Int")
            ]),
            ("second", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .setLiteral([.int(1)]), generatedSwiftType: "Int")
            ])
        ])
        spec.fairness = [.weakFairnessEachActionGroup(["first", "second"])]
        do {
            _ = try spec.compile()
            Issue.record("Mismatched fairness populations were accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.stage == .binding)
            #expect(diagnostic.expected == "actions over the same process population")
        }
    }
}
