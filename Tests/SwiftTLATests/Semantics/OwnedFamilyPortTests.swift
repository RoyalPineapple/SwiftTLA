import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
@testable import UpstreamParity

@Suite(.serialized, .enabled(if: pinnedTLCIsInstalled))
struct OwnedFamilyPortTests {
    private func state(_ order: [Bool], done: Bool, accepted: Bool, nested: Bool) throws -> CanonicalState {
        let positions = try CanonicalValue.function([false, true].map { member in
            CanonicalFunctionEntry(key: .boolean(member), value: .string(order.contains(member) ? "Done" : "record"))
        })
        let family = CanonicalValue.record(["position": positions, "order": .tuple(order.map { .boolean($0) })])
        return CanonicalState(bindings: [
            nested ? "shelf" : "family": nested ? .record(["family": family]) : family,
            "sibling": .record(["position": .string(done ? "Done" : "finish"), "done": .boolean(done)]),
            "accepted": .boolean(accepted)
        ])
    }

    private func run(_ graph: CanonicalGraph) throws -> GraphRun {
        try GraphRun(isComplete: true, graph: graph, observableActions: graph.observedActions, outcome: .noViolation)
    }

    // Family.tla ExpectedRows at every pending subset, starting with {1,2,3}.
    // Next explores the whole row. Only the live rotation in OwnedFamilySiteTests
    // selects 1,2,1. Here either binding may run before or after the sibling.
    private func reference(nested: Bool, site: String) throws -> GraphRun {
        let initial = try state([], done: false, accepted: false, nested: nested)
        var states: [CanonicalState] = []
        var edges: [CanonicalEdge] = []
        for order in [[], [false], [true], [false, true], [true, false]] {
            for done in [false, true] {
                let current = try state(order, done: done, accepted: false, nested: nested)
                states.append(current)
                for member in [false, true] where !order.contains(member) {
                    let next = try state(order + [member], done: done, accepted: false, nested: nested)
                    let label = site + (member ? "(TRUE)" : "(FALSE)")
                    edges.append(.init(source: current.key, action: label, target: next.key))
                }
                if !done {
                    let next = try state(order, done: true, accepted: false, nested: nested)
                    edges.append(.init(source: current.key, action: "sibling_finish", target: next.key))
                } else if order.count == 2 {
                    // Admit iff Rows is empty. The fixture accepts again at TRUE,
                    // and TLC also emits its process termination stutter.
                    let end = try state(order, done: true, accepted: true, nested: nested)
                    states.append(end)
                    for source in [current, end] {
                        edges.append(.init(source: source.key, action: "accept", target: end.key))
                        edges.append(.init(source: source.key, action: "Terminating", target: source.key))
                    }
                }
            }
        }
        return try run(CanonicalGraph(initialStates: [initial], states: states, edges: edges))
    }

    private func observe(_ bundle: TLAModuleBundle, labels: [RenderedAction], callbacks: Int? = nil) throws -> GraphRun {
        let (tools, pin) = try pinnedTLCToolchain()
        let launch = try FiniteGraphCase(id: bundle.root.name,
            exploration: .init(maximumStateLimit: 128, symmetryReduction: .disabled),
            moduleSHA256: SHA256.hex(Data(bundle.tla.utf8)), cfgSHA256: SHA256.hex(Data(bundle.cfg.utf8)),
            arguments: ["-workers", "1", "-fp", "1"], environment: [:], pin: pin,
            renderedActions: labels)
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
            struct Event: Decodable {
                struct Invocation: Decodable {}
                let type: String
                let resolvedActions: [Invocation]?
            }
            let events = try Data(contentsOf: retained.appendingPathComponent("graph-events.jsonl"))
            let decoder = JSONDecoder()
            let records = try events.split(separator: 10).map {
                try decoder.decode(Event.self, from: Data($0))
            }
            let starts = records.filter { $0.type == "initial" }
            let count = capture.graph.graph.initialStateKeys.count
            try #require(starts.count == count)
            if let callbacks {
                let rows = records.filter { $0.type == "transition" }
                try #require(rows.count == callbacks)
                try #require(rows.allSatisfy { $0.resolvedActions?.count == 1 })
            }
            try FileManager.default.removeItem(at: root)
            return capture.graph
        } catch {
            print("Owned family evidence at \(retained.path)")
            throw error
        }
    }

    @Test func guardedProcessesMatchBothCallersAndEveryReturn() throws {
        let source = testSourceFile("GuardedStepExecutionFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: source, encoding: .utf8), file: source.path)
        let initial = try #require(try GuardedProcesses.Machine.initialMachines().first)
        let spec = try CheckedGraphSpecification(result: result, declaration: "GuardedProcesses", deadlock: false,
            nativeStart: { try initial.formalProjection(of: initial.snapshot) })
        // This capture reads the emitted module. A procedure's source label
        // includes its scope, while the callback identifies the exported operator.
        let labels = spec.actions.map {
            RenderedAction(sourceName: $0.emittedBaseName, arguments: $0.arguments, renderedName: $0.renderedName)
        }
        let actual = try observe(spec.tlaBundle, labels: labels, callbacks: 118)
        let position = try #require(spec.positionProjection)
        let reference = try GuardedStepExecutionTests.frameReference(position: position)
        let comparison = compareFiniteGraphs(tlc: actual, swift: try run(reference))
        try #require(comparison.matches, "\(comparison.differences)")
    }

    @Test(arguments: ["DirectFamilyRoom", "NestedFamilyRoom"])
    func allBindingsInterleaveWithTheSibling(_ name: String) throws {
        let folder = packageRoot().appendingPathComponent("Tests/CompositionShapeTests")
        let inputs = try ["OwnedFamilySiteFixtures.swift"].map { file in
            let url = folder.appendingPathComponent(file)
            return (file: url.path, source: try String(contentsOf: url, encoding: .utf8))
        }
        let result = Gate.check(sources: inputs)
        let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
        let exported = try model.exported()
        let bundle = TLAModuleBundle.external(root: .init(name: name, tla: exported.tla, cfg: exported.configuration))
        let nested = name == "NestedFamilyRoom"
        let site = nested ? "shelf_family_record" : "family_record"
        // With no invocation table the bridge records only the operator name.
        // Resolve arguments from TLC's action location, independently of the write.
        let labels: [RenderedAction] = [
            .init(sourceName: site, arguments: [.bool(false)], renderedName: site + "(FALSE)"),
            .init(sourceName: site, arguments: [.bool(true)], renderedName: site + "(TRUE)"),
            .init(sourceName: "sibling_finish", arguments: [], renderedName: "sibling_finish"),
            .init(sourceName: "accept", arguments: [], renderedName: "accept"),
            .init(sourceName: "Terminating", arguments: [], renderedName: "Terminating")
        ]
        let actual = try observe(bundle, labels: labels)
        let expected = try reference(nested: nested, site: site)
        let comparison = compareFiniteGraphs(tlc: actual, swift: expected)
        try #require(comparison.matches, "\(comparison.differences)")
        let graph = actual.graph
        #expect(graph.initialStateKeys.count == 1)
        #expect(graph.states.count == 12)
        #expect(graph.edgeCount == 21)

        // Collapse just the first TRUE label to FALSE. Both concrete targets,
        // every reachable state, all labels and the edge count survive.
        let start = try #require(graph.initialStateKeys.first)
        let original = try #require(graph.edges.first { $0.source == start && $0.action == site + "(TRUE)" })
        var changed = graph.edges
        changed.remove(original)
        changed.insert(.init(source: start, action: site + "(FALSE)", target: original.target))
        let initial = try #require(graph.states[start])
        let collapsed = try CanonicalGraph(initialStates: [initial], states: graph.states.values, edges: changed)
        #expect(collapsed.observedActions == graph.observedActions)
        #expect(collapsed.edgeCount == graph.edgeCount)
        let differences = compareFiniteGraphs(tlc: try run(collapsed), swift: expected).differences
        #expect(differences == [.edges(tlc: changed, swift: graph.edges)])
    }

    // DynamicFamily.graph contains the complete desk reference. Keep every id
    // and binding in the action, even for Resume(1) and Resume(2) at one state.
    private func deskState(_ key: Substring) throws -> CanonicalState {
        let parts = key.split(separator: ",")
        try #require(parts.count == 3)
        var workers: [CanonicalFunctionEntry] = []
        for id in 1...2 where parts[id] != "." {
            let code = parts[id]
            let order = code.dropLast().map { $0 == "T" }
            let counters = try CanonicalValue.function([false, true].map { member in
                CanonicalFunctionEntry(key: .boolean(member), value: .string(order.contains(member) ? "Done" : "record"))
            })
            let worker = CanonicalValue.record([
                "order": .tuple(order.map { .boolean($0) }), "resumed": .boolean(code.last == "+"), "position": counters
            ])
            workers.append(.init(key: .constant("DynamicFamilyWorker\(id)"), value: worker))
        }
        return try CanonicalState(bindings: ["opened": .boolean(parts[0] == "1"), "workers": .function(workers)])
    }

    @Test func dynamicFamilyDeskPreservesEveryCopyAndBinding() throws {
        let tests = packageRoot().appendingPathComponent("Tests")
        let sources = try ["DynamicFamilyWorker", "DynamicFamilyDesk"].map { name in
            let url = tests.appendingPathComponent("CompositionShapeTests/\(name).swift")
            return (file: url.path, source: try String(contentsOf: url, encoding: .utf8))
        }
        let result = Gate.check(sources: sources, copies: ["workers": 2])
        let name = "DynamicFamilyDesk"
        let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
        let exported = try model.exported()
        let bundle = TLAModuleBundle.external(root: .init(name: name, tla: exported.tla, cfg: exported.configuration))
        var labels = [RenderedAction(sourceName: "open", arguments: [], renderedName: "Open")]
        for id in 1...2 {
            let worker = TLAValue.constant("DynamicFamilyWorker\(id)")
            labels.append(.init(sourceName: "hire", arguments: [worker], renderedName: "Hire(\(id))"))
            labels.append(.init(sourceName: "resume", arguments: [worker], renderedName: "Resume(\(id))"))
            for bit in [false, true] {
                labels.append(.init(sourceName: "workers_record", arguments: [worker, .bool(bit)],
                                    renderedName: "Record(\(id),\(bit ? "TRUE" : "FALSE"))"))
            }
        }
        let file = tests.appendingPathComponent("Fixtures/DynamicFamily.graph")
        let rows = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        var starts: [CanonicalState] = []
        var states: Set<CanonicalState> = []
        var edges: [CanonicalEdge] = []
        for row in rows {
            let fields = row.split(separator: " ")
            let from = try deskState(fields[0])
            states.insert(from)
            if fields.count == 1 {
                starts.append(from)
            } else {
                let to = try deskState(fields[2])
                states.insert(to)
                edges.append(.init(source: from.key, action: String(fields[1]), target: to.key))
            }
        }
        let expected = try run(CanonicalGraph(initialStates: starts, states: states, edges: edges))
        let actual = try observe(bundle, labels: labels, callbacks: 230)
        let comparison = compareFiniteGraphs(tlc: actual, swift: expected)
        try #require(comparison.matches, "\(comparison.differences)")
        #expect(actual.graph.initialStateKeys.count == 1)
        #expect(actual.graph.states.count == 110)
        #expect(actual.graph.edgeCount == 230)
        #expect(actual.graph.edges.filter { $0.source == $0.target }.count == 65)
    }
}
