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
        // Original machine-owned root TLA and CFG bytes, captured before export moved into the compiler.
        let configurations = [
            "Safety4Processors": "5aed9d91ee9a26af321b0dfbc0bdb9786c3c315911ae442ec545badb8791d245",
            "Liveness3Processors": "240e531e7792b06ceb07cd0a254c470ff43dc19b13b2af51e01dbdc399d9511b",
        ]
        for scenario in scenarios {
            let output = try compiled.render(validation: scenario)
            let other = try #require(scenarios.first { $0.name != scenario.name })
            #expect(throws: EvidenceFormatError.self) { try renderCorpusValidation(other, rendered: output) }
            #expect(SHA256.hex(Data(output.tlaBundle.tla.utf8)) == "3acf350ca31a38e3e6238b6440ed92877263cc2535196919997baded2983866f")
            #expect(SHA256.hex(Data(output.tlaBundle.cfg.utf8)) == configurations[scenario.name])
            #expect(output.checkNames == Set(scenario.checking.properties.compactMap { scenario.formalPropertyNames[$0] }))
            let machine = try #require(try scenario.initialMachines().first)
            let native = try machine.actionCandidates().map { try machine.formalCall(for: $0).description }
            #expect(Set(output.actions.map(\.renderedName)) == Set(native))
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

        let limitKey = try #require(TLAStateProjection.Token(validating: "limit"))
        let config = try TLAStateProjection(validating: [.init(token: limitKey, value: .int(2))])
        let actual = try program.render(validation: nil, configuration: config)
        #expect(actual.actions.map(\.arguments) == [[.int(1), .int(1)], [.int(2), .int(1)], [.int(2), .int(2)]])
        #expect(actual.actions.map(\.renderedName) == ["select(1, 1)", "select(2, 1)", "select(2, 2)"])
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
