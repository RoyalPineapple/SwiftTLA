import Foundation
import SwiftTLA
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import UpstreamParity

@Suite(.serialized, .enabled(if: pinnedTLCIsInstalled))
struct NestedInitialChoicePortTests {
    // Chosen.tla, starts.json SHA-256 dadebe47be315793aaf09b4ad11deeca16da1c79e6b1382fc7e244f21106e54f
    // Settings are definitions, not state variables. The seven-step boundary exercises
    // the nested limit. InitialValueTests checks all three Swift settings directly.
    private func state(_ place: Int, _ pick: Int, _ value: Int, _ other: Int) -> CanonicalState {
        CanonicalState(bindings: [
            "place": .integer(place),
            "shelf": .record(["pick": .integer(pick), "limit": .record(["value": .integer(value)])]),
            "other": .record(["value": .integer(other)])
        ])
    }

    private func reference() throws -> GraphRun {
        var starts: [CanonicalState] = []
        var states: [CanonicalState] = []
        var edges: [CanonicalEdge] = []
        for bits in 0..<8 {
            let place = bits / 4
            let pick = (bits / 2) % 2
            let other = bits % 2
            let chain = (0...7).map { state(place, pick, $0, other) }
            starts += chain.prefix(2)
            states += chain
            for (from, to) in zip(chain, chain.dropFirst()) {
                edges.append(.init(source: from.key, action: "advance", target: to.key))
            }
        }
        let graph = try CanonicalGraph(initialStates: starts, states: states, edges: edges)
        return try GraphRun(isComplete: true, graph: graph, observableActions: graph.observedActions, outcome: .noViolation)
    }

    private func observe(_ bundle: TLAModuleBundle) throws -> GraphRun {
        let (tools, pin) = try pinnedTLCToolchain()
        let launch = try FiniteGraphCase(id: bundle.root.name,
            exploration: .init(maximumStateLimit: 64, symmetryReduction: .disabled),
            moduleSHA256: SHA256.hex(Data(bundle.tla.utf8)), cfgSHA256: SHA256.hex(Data(bundle.cfg.utf8)),
            arguments: ["-workers", "1", "-fp", "1"], environment: [:], pin: pin)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let work = root.appendingPathComponent("work")
        let retained = root.appendingPathComponent("observed")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let request = TLCProcessRequest(javaExecutable: tools.java, jar: tools.jar, bridgeJar: tools.bridgeJar,
            bundle: bundle, graphEvents: work.appendingPathComponent("events.jsonl"),
            traceOutput: work.appendingPathComponent("counterexample.json"),
            workingDirectory: work, finiteGraphCase: launch, runID: UUID(), invocation: .finiteGraph,
            referenceArtifacts: tools.artifacts)
        do {
            let capture = try TLCProcessAdapter().capture(request, retainingIn: retained)
            try #require(capture.outcome == .completed, "Evidence at \(retained.path)")
            // The canonical graph coalesces equal initial states. Check callback
            // multiplicity separately, without depending on TLC enumeration order.
            struct Event: Decodable { let type: String }
            let events = try Data(contentsOf: retained.appendingPathComponent("graph-events.jsonl"))
            let decoder = JSONDecoder()
            let starts = try events.split(separator: 10).filter {
                try decoder.decode(Event.self, from: Data($0)).type == "initial"
            }
            let count = capture.graph.graph.initialStateKeys.count
            try #require(starts.count == count)
            try FileManager.default.removeItem(at: root)
            return capture.graph
        } catch {
            print("Nested start evidence at \(retained.path)")
            throw error
        }
    }

    private func exportedFixture(_ name: String) throws -> TLAModuleBundle {
        let folder = packageRoot().appendingPathComponent("Tests/CompositionShapeTests")
        let inputs = try ["MultipleStartFixtures.swift", "InitialValueFixtures.swift"].map { file in
            let url = folder.appendingPathComponent(file)
            return (file: url.path, source: try String(contentsOf: url, encoding: .utf8))
        }
        let result = Gate.check(sources: inputs)
        let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
        let exported = try model.exported()
        return .external(root: .init(name: name, tla: exported.tla, cfg: exported.configuration))
    }

    @Test func dependentMemberStartsRespectTheChosenBound() throws {
        let bundle = try exportedFixture("OrderedChoicePair")
        let actual = try observe(bundle)
        var starts: [CanonicalState] = []
        for (bound, value) in [(2, 0), (2, 1), (1, 0)] {
            for left in 0...1 {
                for right in 0...1 {
                    starts.append(CanonicalState(bindings: [
                        "selection": .record(["bound": .integer(bound), "value": .integer(value)]),
                        "left": .record(["value": .integer(left)]),
                        "right": .record(["value": .integer(right)])
                    ]))
                }
            }
        }
        #expect(actual.graph.initialStateKeys == Set(starts.map(\.key)))
        #expect(actual.graph.states.count == 12)
    }

    @Test func independentStartsSurviveEvenWhenOneCanReachAnother() throws {
        let bundle = try exportedFixture("ChosenStore")
        let actual = try observe(bundle)
        let expected = try reference()
        let comparison = compareFiniteGraphs(tlc: actual, swift: expected)
        try #require(comparison.matches, "\(comparison.differences)")
        let graph = actual.graph
        #expect(graph.initialStateKeys.count == 16)
        #expect(graph.states.count == 64)
        #expect(graph.edgeCount == 56)

        // Chosen.Bug="drop": 1101 still advances to 1111. A graph comparison
        // that checks only reachable states and labelled edges misses this defect.
        let control = #"""
            ---- MODULE MissingStart ----
            EXTENDS ChosenStore
            Fewer == Init /\ ~(place = 1 /\ shelf.pick = 1 /\ shelf.limit.value = 1 /\ other.value = 1)
            Settings == shelf_end = 7 /\ other_end = 5
            ====
            """#
        let dropped = try observe(.external(root: .init(name: "MissingStart", tla: control,
            cfg: "INIT Fewer\nNEXT Next\nINVARIANT Settings\nCHECK_DEADLOCK FALSE\n"),
            imports: [.init(name: "ChosenStore", tla: bundle.tla)],
            dependencies: [.init(importingModule: "MissingStart", importedModule: "ChosenStore", structuralPath: [])]))
        let missing = state(1, 1, 1, 1).key
        let reduced = graph.initialStateKeys.subtracting([missing])
        try #require(reduced.count == 15)
        #expect(dropped.graph.initialStateKeys == reduced)
        #expect(dropped.graph.states == graph.states)
        #expect(dropped.graph.edges == graph.edges)
        let differences = compareFiniteGraphs(tlc: dropped, swift: expected).differences
        #expect(differences == [.initialStates(tlc: reduced, swift: graph.initialStateKeys)])
    }
}
