import Foundation
import enum SwiftTLAGateCore.Gate
import PortTestScope
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import Testing
import PortRegistry
import UpstreamPorts
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct PublishedPortCompilerTests {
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
        let file = Parser.parse(source: try String(contentsOf: portSource(path), encoding: .utf8))
        return try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == name }, "\(path) must declare struct \(name)")
    }

    @Test("Published ports emit native members on a test worker", arguments: [
        ("SpecifyingSystems/AdvancedExamples/InnerSerial.swift", "InnerSerialModel"),
        ("KeyValueStore/KVsnap.swift", "KVsnapModel"),
        ("LearnProofs/FindHighest.swift", "FindHighestModel"),
        ("dag-consensus/SailfishConsensus.swift", "SailfishConsensus"),
        ("braf/RandomAccessFile.swift", "RandomAccessFileModel")
    ])
    func portNativeMembers(_ path: String, _ declaration: String) throws {
        let model = try portDeclaration(path, named: declaration)
        let compiled = try CompiledModel(declaration: model, fileName: path)
        try expectVisitOutcomes(in: compiled)
    }

    /// A refinement names models in other files of the target, so the gate reads those files too,
    /// as the SwiftTLAGate plugin reads the whole target.
    @Test("Published refinements emit native members with their target in scope", arguments: [
        ("Paxos/TuringPaxos.swift", "TuringPaxosModel",
         ["Paxos/TuringVoting.swift", "PaxosHowToWinATuringAward/TuringConsensus.swift"]),
        ("allocator/SchedulingAllocator.swift", "SchedulingAllocatorModel", ["allocator/SimpleAllocator.swift"])
    ])
    func refinementNativeMembers(_ path: String, _ declaration: String, _ refined: [String]) throws {
        let model = try portDeclaration(path, named: declaration)
        let file = try #require(model.root.as(SourceFileSyntax.self))
        let links = LinkedDeclarations(TLAStandardLibrary.linked)
        let siblings = try refined.map { try String(contentsOf: portSource($0), encoding: .utf8) }
        let read = Gate.checkedDeclaration(named: declaration, in: file, file: path,
                                           linked: links.gateSourceTexts + siblings)
        #expect(read.diagnostics.isEmpty, "\(read.diagnostics)")
        let checked = try #require(read.declaration)
        let compiled = try CompiledModel(declaration: model, fileName: path, links: links, checked: checked)
        try expectVisitOutcomes(in: compiled)
    }

    private func portSource(_ path: String) -> URL {
        packageRoot().appendingPathComponent("Examples/Sources/UpstreamPorts/\(path)")
    }

    private func expectVisitOutcomes(in compiled: CompiledModel) throws {
        let declarations = try compiled.nativeMembers()
        let visit = try #require(declarations.compactMap { $0.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "visitOutcomes" })
        let input = try #require(visit.signature.parameterClause.parameters.first)
        #expect(input.firstName.text == "for")
        #expect(input.type.trimmedDescription == "Action?")
    }

    @Test("HourClock preserves all twelve initial states and labeled transitions without control state")
    func preservesHourClockGraph() throws {
        let scenario = try #require(HourClockChecks.scenarios.map(\.request).first)
        let graph = try scenario.explore(maximumStates: 12)
        #expect(graph.initialStates.count == 12)
        #expect(graph.transitions.count == 12)
        #expect(graph.transitions.values.flatMap { $0 }.count == 12)
        #expect(graph.deadlockedStates.isEmpty)
        for (source, successors) in graph.transitions {
            let successor = try #require(successors.first)
            #expect(successor.target.hr == (source.hr == 12 ? 1 : source.hr + 1))
            #expect(successor.action == .tick)
        }
        let run = try NativeScenarioRun(scenario, maximumStates: 12)
        try run.validateExpectations()
        let rendered = try renderCorpusValidation(scenario)
        let channel = try #require(ChannelChecks.scenarios.map(\.request).first { $0.name == scenario.name })
        #expect(throws: EvidenceFormatError.invalidField(record: channel.name, field: "compiled validation identity")) {
            try renderCorpusValidation(channel, rendered: rendered)
        }
        // A one-step forever loop stores no native program counter. The
        // formal process can only visit HCnxt, so its terminal action is unreachable.
        let machine = try #require(try scenario.initialMachines().first)
        for state in graph.transitions.keys {
            #expect(try machine.formalProjection(of: state).entries.map(\.token.description) == ["hr"])
        }
        let projection = try #require(rendered.positionProjection?.processes.first)
        #expect(projection.native == nil)
        #expect(try projection.position("HCnxt") == "HCnxt")
        #expect(throws: EvidenceFormatError.self) { try projection.position("Done") }
        #expect(rendered.actions.map(\.emittedBaseName) == ["HCnxt"])
        #expect(rendered.tlaBundle.tla.contains(#"""
            Init ==
                /\ hr \in 1..12
                /\ position = "HCnxt"

            HCnxt ==
                /\ position = "HCnxt"
                /\ hr' = (IF hr = 12 THEN 1 ELSE hr + 1)
                /\ position' = "HCnxt"

            Terminating ==
                /\ position = "Done"
                /\ UNCHANGED vars

            Next ==
                \/ HCnxt
                \/ Terminating
            """#))
    }

    @Test("A linked Paxos export can be reused by its concrete validation")
    func reusesLinkedValidation() throws {
        let scenario = try #require(try TuringPaxosChecks.scenarios.map(\.request).first { $0.name == "MCPaxos" })
        let rendered = try renderCorpusValidation(scenario)
        guard case .compiled(let linked, _, _) = rendered.tlaBundle.provenance else {
            Issue.record("Expected a compiled Paxos bundle")
            return
        }
        #expect(linked.value != scenario.compilationIdentity)
        let reused = try renderCorpusValidation(scenario, rendered: rendered)
        #expect(reused.tlaBundle.provenance == rendered.tlaBundle.provenance)
    }

    @Test("The registered checker regenerates both configured Dijkstra exports")
    func compilerRendersConfiguredPopulations() throws {
        let scenarios = [DijkstraMutexChecks.fourProcessSafety.request, DijkstraMutexChecks.threeProcessLiveness.request]
        try #require(Set(scenarios.map(\.name)) == ["Safety4Processors", "Liveness3Processors"])
        let labels = ["Li0", "Li1", "Li2", "Li3a", "Li3b", "Li3c", "Li3d", "Li4a", "Li4b", "cs", "Li5", "Li6", "ncs"]
        for scenario in scenarios {
            let output = try renderCorpusValidation(scenario)
            let other = try #require(scenarios.first { $0.name != scenario.name })
            #expect(throws: EvidenceFormatError.self) { try renderCorpusValidation(other, rendered: output) }
            // TypeOK checks the declared field types. Proc and the selected properties still vary by configuration.
            #expect(output.tlaBundle.tla.contains("\nTypeOK ==\n"))
            let safety = scenario.name == "Safety4Processors"
            var expectedLines = [
                safety ? "SPECIFICATION Spec" : "SPECIFICATION NonCriticalMayStutter",
                "CONSTANT None = None", "CONSTANT p1 = p1", "CONSTANT p2 = p2",
                "CONSTANT p3 = p3", "CONSTANT p4 = p4",
                safety ? "CONSTANT Proc = {p1, p2, p3, p4}" : "CONSTANT Proc = {p1, p2, p3}"
            ]
            expectedLines += labels.map { "INVARIANT \($0)_defined" }
            expectedLines += ["INVARIANT MutualExclusion", "INVARIANT TypeOK"]
            if !safety { expectedLines.append("PROPERTY DeadlockFreedom") }
            expectedLines.append("CHECK_DEADLOCK TRUE")
            #expect(output.tlaBundle.cfg == expectedLines.joined(separator: "\n") + "\n")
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
            _ source: Source, into _: KeyPath<SimpleAllocatorModel, Target>
        ) throws -> Target {
            try _NativeMachineOperations.checkedProjection(source)
        }
        let source: TotalMap<SchedulingAllocatorModel.Client, Set<SchedulingAllocatorModel.Resource>> = TotalMap([
            .c1: [.r1, .r2], .c2: []
        ])
        let mapped = try project(source, into: \.alloc)
        #expect(mapped.count == 2)
        #expect(mapped[.c1] == [.r1, .r2])
        #expect(mapped[.c2] == [])

        let invalid: [SchedulingAllocatorModel.Client: Set<SchedulingAllocatorModel.Client>] = [.c1: [.c2]]
        #expect(throws: TLAStateProjectionDiagnostic.self) {
            _ = try project(invalid, into: \.alloc)
        }
    }
}
