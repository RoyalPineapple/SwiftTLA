import Foundation
import PortTestScope
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import Testing
import PortRegistry
import UpstreamFormalModules
import UpstreamPorts
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct PublishedPortCompilerTests {
    @Test("Readers–Writers emits one ordered choice over active actors")
    func readerWriterChoice() throws {
        let source = packageRoot().appendingPathComponent("Ports/Sources/UpstreamPorts/ReadersWriters/ReadersWriters.swift")
        let compiled = try CompiledModel(contentsOf: source, declarationNamed: "ReadersWritersModel")
        let machine = try #require(try compiled.nativeMembers().compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let members = machine.memberBlock.members.map(\.decl)
        let method = try #require(members.compactMap { $0.as(FunctionDeclSyntax.self) }.first {
            $0.body?.description.contains("// releaseAnyActiveActor\n") == true
        })
        let tokens = method.tokens(viewMode: .sourceAccurate).map(\.text)
        #expect(tokens.filter { $0 == "_nativeVisitCandidates" }.count == 1)
        #expect(tokens.contains("if"))
        #expect(!tokens.contains { $0.hasPrefix("_actionPart") })
    }

    @Test("Every published model and assumption module uses the struct frontend")
    func portAuthoringSurface() throws {
        let catalog = publishedPorts()
        let registered = catalog.models.map { ($0.file, $0.declaration) }
            + catalog.assumptions.map { ($0.file, $0.declaration) }
        #expect(!registered.isEmpty)
        for (path, name) in registered {
            let model = try portDeclaration(path, named: name)
            #expect(ModelSourceCompiler.modelAttribute(in: model) != nil, "\(path) · \(name)")
            #expect(ModelSourceCompiler.isStructModel(model), "\(path) · \(name)")
        }
    }

    private func portDeclaration(_ path: String, named name: String) throws -> StructDeclSyntax {
        let source = packageRoot().appendingPathComponent("Ports/Sources/UpstreamPorts/\(path)")
        let file = Parser.parse(source: try String(contentsOf: source, encoding: .utf8))
        return try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == name }, "\(path) must declare struct \(name)")
    }

    @Test("Published ports emit native members on a test worker", arguments: [
        ("SpecifyingSystems/AdvancedExamples/InnerSerial.swift", "InnerSerialModel"),
        ("KeyValueStore/KVsnap.swift", "KVsnapModel"),
        ("LearnProofs/FindHighest.swift", "FindHighestModel"),
        ("dag-consensus/SailfishConsensus.swift", "SailfishConsensus"),
        ("Paxos/TuringPaxos.swift", "TuringPaxosModel"),
        ("allocator/SchedulingAllocator.swift", "SchedulingAllocatorModel"),
        ("braf/RandomAccessFile.swift", "RandomAccessFileModel"),
    ])
    func portNativeMembers(_ path: String, _ declaration: String) throws {
        let model = try portDeclaration(path, named: declaration)
        let actionName = ModelSourceCompiler.modelHeader(in: model)?.actions
        let compiled = try CompiledModel(declaration: model, fileName: path, linked: publishedPorts().linked)
        let machine = try #require(try compiled.nativeMembers().compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let members = machine.memberBlock.members.map(\.decl)
        if let action = actionName {
            let alias = try #require(members.compactMap { $0.as(TypeAliasDeclSyntax.self) }.first { $0.name.text == "Action" })
            #expect(alias.initializer.value.trimmedDescription == "\(declaration).\(action)")
        } else {
            #expect(members.contains { $0.as(EnumDeclSyntax.self)?.name.text == "Action" })
        }
    }

    @Test("HourClock preserves all twelve initial states and labeled transitions without control state")
    func preservesHourClockGraph() throws {
        let scenario = try #require(HourClockChecks.scenarios.first)
        let graph = try scenario.explore(maximumStates: 12)
        #expect(graph.initialStates.count == 12)
        #expect(graph.transitions.count == 12)
        #expect(graph.transitions.values.flatMap { $0 }.count == 12)
        #expect(graph.deadlockedStates.isEmpty)
        for (source, successors) in graph.transitions {
            let successor = try #require(successors.first)
            #expect(successor.target.state.hr == (source.state.hr == 12 ? 1 : source.state.hr + 1))
            #expect(successor.action == .tick)
        }
        let run = try NativeScenarioRun(scenario, maximumStates: 12)
        try run.validateExpectations()
        let rendered = try renderCorpusValidation(scenario)
        let channel = try #require(ChannelChecks.scenarios.first { $0.name == scenario.name })
        #expect(throws: EvidenceFormatError.invalidField(record: channel.name, field: "compiled validation identity")) {
            try renderCorpusValidation(channel, rendered: rendered)
        }
        #expect(rendered.tlaBundle.tla.contains("VARIABLES hr\n"))
        #expect(!rendered.tlaBundle.tla.contains("Terminating =="))
        #expect(try rendered.plusCalBundle().root.cfg == rendered.tlaBundle.root.cfg)
    }

    @Test("A linked Paxos export can be reused by its concrete validation")
    func reusesLinkedValidation() throws {
        let scenario = try #require(try TuringPaxosChecks.scenarios.first { $0.name == "MCPaxos" })
        let rendered = try renderCorpusValidation(scenario)
        guard case .compiled(let linked, _, _) = rendered.tlaBundle.provenance else {
            Issue.record("Expected a compiled Paxos bundle")
            return
        }
        #expect(linked.value != scenario.compilationIdentity)
        let reused = try renderCorpusValidation(scenario, rendered: rendered)
        #expect(reused.tlaBundle.provenance == rendered.tlaBundle.provenance)
    }

    @Test("The source compiler regenerates both configured Dijkstra exports")
    func compilerRendersConfiguredPopulations() throws {
        let source = packageRoot()
            .appendingPathComponent("Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift")
        let compiled = try CompiledModel(source: String(contentsOf: source, encoding: .utf8), declarationNamed: "DijkstraMutexModel")
        let scenarios = [DijkstraMutexChecks.fourProcessSafety, DijkstraMutexChecks.threeProcessLiveness]
        try #require(Set(scenarios.map(\.name)) == ["Safety4Processors", "Liveness3Processors"])
        // Both configurations exercise the same machine with different populations and checks.
        let configurations = [
            "Safety4Processors": "89f4373ced8b15779d3fac89880b5d5cddd9c422329298ed60f528bb86856b2d",
            "Liveness3Processors": "ccdf4d54e2adeb62d36972cadd7fd78aff5dc7e23eeb7d577e0bde6dd7a19e76",
        ]
        let labels = ["Li0", "Li1", "Li2", "Li3a", "Li3b", "Li3c", "Li3d", "Li4a", "Li4b", "cs", "Li5", "Li6", "ncs"]
        for scenario in scenarios {
            let output = try compiled.render(validation: scenario)
            let other = try #require(scenarios.first { $0.name != scenario.name })
            #expect(throws: EvidenceFormatError.self) { try renderCorpusValidation(other, rendered: output) }
            // TypeOK checks the declared field types. Proc and the selected properties still vary by configuration.
            #expect(output.tlaBundle.tla.contains("\nTypeOK ==\n"))
            #expect(output.tlaBundle.cfg.contains("\nINVARIANT TypeOK\n"))
            #expect(SHA256.hex(Data(output.tlaBundle.cfg.utf8)) == configurations[scenario.name])
            #expect(output.checkNames == Set(scenario.checking.properties.compactMap { scenario.formalPropertyNames[$0] }))
            let machine = try #require(try scenario.initialMachines().first)
            let candidates = try machine.actionCandidates()
            let native = try candidates.map { try machine.formalCall(for: $0) }
            let expected = Set(labels.flatMap { label in
                scenario.configuration.processes.map { FormalActionCall(name: label, arguments: [$0.tlaValue]) }
            })
            #expect(Set(native.filter { $0.name != "Terminating" }) == expected)
            #expect(Set(output.actions.map(\.renderedName)).subtracting(["Terminating"]) == Set(expected.map(\.description)))
            for (candidate, call) in zip(candidates, native) where call.name == "Terminating" {
                #expect(try !machine.isEnabled(candidate))
            }
        }
    }

    @Test("refinement mappings preserve nested resource sets and reject values from the wrong domain")
    func projectsAllocatedResources() throws {
        func project<Source: TLAValueType, Target: TLAValueType>(
            _ source: Source, into _: KeyPath<SimpleAllocatorModel.Machine.State, Target>
        ) throws -> Target {
            try _NativeMachineOperations.checkedProjection(source)
        }
        let source: [SchedulingAllocatorModel.Client: Set<SchedulingAllocatorModel.Resource>] = [
            .c1: [.r1, .r2], .c2: []
        ]
        let mapped = try project(source, into: \.alloc)
        #expect(mapped.count == 2)
        #expect(mapped[.c1] == [.r1, .r2])
        #expect(mapped[.c2] == [])

        let invalid: [SchedulingAllocatorModel.Client: Set<SchedulingAllocatorModel.Client>] = [.c1: [.c2]]
        #expect(throws: TLAStateProjectionDiagnostic.self) {
            _ = try project(invalid, into: \.alloc)
        }
    }

    @Test("Util definitions execute without flattening their Functions dependency")
    func executesUtilModuleDefinitions() throws {
      let add = FormalOperator.lambda(.init(
        parameters: ["left", "right"],
        body: .add(.variable("left"), .variable("right"))
      ))
      let reduced = StateExpr.operatorApplication(
        .reference("ReduceSet", arity: 3), [
          .operator(add),
          .value(.setLiteral([.int(1), .int(2), .int(3)])),
          .value(.int(0))
        ]
      )
      let index = StateExpr.operatorApplication(
        .reference("Index", arity: 2), [
          .value(.tupleLiteral([.value(.string("a")), .value(.string("b"))])),
          .value(.value(.string("b")))
        ]
      )
      let sequenceSet = StateExpr.operatorApplication(
        .reference("SeqToSet", arity: 1), [
          .value(.tupleLiteral([.int(2), .int(1), .int(2)]))
        ]
      )
      let permutations = StateExpr.operatorApplication(
        .reference("PermSeqs", arity: 1), [
          .value(.setLiteral([.int(1), .int(2)]))
        ]
      )

      let util = try ModuleLinker.resolve(root: KeyValueStoreUtil.module)
        .linkedOperators.formalOperatorDefinitions
      #expect(try compiledValue(reduced, formalOperators: util) == .int(6))
      #expect(try compiledValue(index, formalOperators: util) == .int(2))
      #expect(try compiledValue(sequenceSet, formalOperators: util) == .set([.int(1), .int(2)]))
      #expect(try compiledValue(permutations, formalOperators: util) == .set([
        .tuple([.int(1), .int(2)]), .tuple([.int(2), .int(1)])
      ]))
      // A library module reaches TLA+ as an import of a model that uses it.
      let imported = try #require(try utilUser(reduced).compile().productExport().tlaBundle.imports
        .first { $0.name == "Util" })
      #expect(imported.tla.contains("ReduceSet(op(_, _),"))
    }

    /// A model that imports the bundled Util module and assigns the value to its one variable.
    private func utilUser(_ value: StateExpr) -> TLASpec {
      canonicalTestSpec(variables: [("total", .value(.int(0)))],
        actions: [("reduce", .assign(.named("total"), value), [])],
        imports: [KeyValueStoreUtil.module])
    }

    @Test("the bundled KeyValueStore Util module preserves its upstream imports")
    func bundledUtilModulePreservesImports() throws {
        let add = FormalOperator.lambda(.init(parameters: ["left", "right"],
          body: .add(.variable("left"), .variable("right"))))
        let reduced = StateExpr.operatorApplication(.reference("ReduceSet", arity: 3),
          [.operator(add), .value(.setLiteral([.int(1), .int(2)])), .value(.int(0))])
        let bundle = try utilUser(reduced).compile().productExport().tlaBundle
        #expect(bundle.imports.map(\.name) == ["Folds", "Functions", "Util"])
    }
}
