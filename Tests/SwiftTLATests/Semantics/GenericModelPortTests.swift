import Foundation
import SwiftTLA
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import UpstreamParity

@Suite(.serialized, .enabled(if: pinnedTLCIsInstalled))
struct GenericModelPortTests {
    private enum Control: String {
        case swapPutLabels
        case blockSinglePop
        case substituteMute
    }

    /// Compare the downstream program with an independent, complete table.
    /// A callback is one observation. The graph counts each labelled edge once.
    private func compare(
        _ name: String, states: [CanonicalState], edges: [(Int, String, Int)], actions: [RenderedAction] = [],
        requestValue: String? = nil, control: Control? = nil
    ) throws {
        let sources = packageRoot().appendingPathComponent("Tests/Fixtures/RenamedHolder/Sources")
        func source(_ path: String) throws -> (file: String, source: String) {
            let url = sources.appendingPathComponent(path)
            var text = try String(contentsOf: url, encoding: .utf8)
            if control == .blockSinglePop && path == "RelayKit/SendableInbox.swift" {
                text = text.replacingOccurrences(of: "!pending.isEmpty", with: "pending.count == 2")
            }
            return (url.path, text)
        }
        let client = requestValue == nil ? "DoorClient/main.swift" : "DoorClient/Exchange.swift"
        let library = requestValue == nil ? ["Forwarder", "SendableInbox"] : ["Transfer"]
        let result = try Gate.check(sources: [source(client)], values: requestValue.map { ["request": $0] } ?? [:],
            libraries: ["RelayKit": library.map { try source("RelayKit/\($0).swift") }])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == name })
        let exported = try model.exported()
        if name == "Door" {
            #expect(exported.tla.contains("WF_vars(receiver_ring)"))
            #expect(exported.tla.contains("WF_vars(mark)"))
        } else if name == "Inbox" {
            #expect(exported.tla.contains("BOOLEAN"))
            #expect(exported.configuration.contains("bounded"))
        }
        let bundle = TLAModuleBundle.external(root: .init(name: name, tla: exported.tla, cfg: exported.configuration))
        let (tools, pin) = try pinnedTLCToolchain()
        let launch = try FiniteGraphCase(id: name, exploration: .init(maximumStateLimit: states.count, symmetryReduction: .disabled),
            moduleSHA256: SHA256.hex(Data(bundle.tla.utf8)), cfgSHA256: SHA256.hex(Data(bundle.cfg.utf8)),
            arguments: ["-workers", "1", "-fp", "1"], environment: [:], pin: pin, renderedActions: actions)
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
            var occurrences: [TLCGraphTransition] = []
            let outcome = try TLCProcessAdapter().run(request, retainingIn: retained)
            try #require(outcome == .completed)
            let capture = try TLCProcessCapture(reading: request, outcome: outcome, retainedIn: retained) {
                occurrences.append($0)
            }
            let expected = try CanonicalGraph(initialStates: [states[0]], states: states,
                edges: edges.map { CanonicalEdge(source: states[$0.0].key, action: $0.1, target: states[$0.2].key) })
            let reference = try GraphRun(isComplete: true, graph: expected, observableActions: expected.observedActions,
                                         outcome: .noViolation)
            let comparison = compareFiniteGraphs(tlc: capture.graph, swift: reference)
            let actual = capture.graph.graph
            let observedStates = Set(actual.states.keys)
            let expectedStates = Set(expected.states.keys)
            switch control {
            case nil:
                try #require(comparison.matches, "\(comparison.differences)")
            case .swapPutLabels:
                // The queues, action set and counts all survive a swapped input binding.
                try #require(comparison.differences == [.edges(tlc: actual.edges, swift: expected.edges)],
                             "\(comparison.differences)")
            case .blockSinglePop, .substituteMute:
                try #require(comparison.differences == [
                    .states(tlc: observedStates, swift: expectedStates),
                    .edges(tlc: actual.edges, swift: expected.edges)
                ], "\(comparison.differences)")
            }
            if control == .blockSinglePop {
                // Both singleton pops are missing. The used empty queue becomes unreachable.
                let usedEmpty = states[1].key
                #expect(observedStates == expectedStates.subtracting([usedEmpty]))
                let surviving = expected.edges.filter { $0.source != usedEmpty && $0.target != usedEmpty }
                #expect(actual.edges == surviving)
            } else {
                try #require(occurrences.count == edges.count, "\(occurrences)")
            }
            try #require(occurrences.count == actual.edgeCount, "\(occurrences)")
            let label = control.map { "\(name) \($0.rawValue)" } ?? name
            let size = "\(actual.states.count) states, \(actual.edgeCount) labelled edges"
            print("\(label) · \(size), \(occurrences.count) observations")
            try FileManager.default.removeItem(at: root)
        } catch {
            print("\(name) failed port evidence at \(retained.path)")
            throw error
        }
    }

    @Test func renamedHolderPreservesBothProcessOrders() throws {
        func state(_ recorded: Bool, _ rang: Bool) -> CanonicalState {
            CanonicalState(bindings: [
                "position": .string(recorded ? "Done" : "mark"), "recorded": .boolean(recorded),
                "receiver": .record(["position": .string(rang ? "Done" : "ring"), "rang": .boolean(rang)])
            ])
        }
        // TLA+ makes the terminal loop explicit. Native execution has no turn there.
        try compare("Door", states: [state(false, false), state(true, false), state(false, true), state(true, true)],
            edges: [(0, "mark", 1), (0, "receiver_ring", 2), (1, "receiver_ring", 3), (2, "mark", 3), (3, "Terminating", 3)])
    }

    @Test func importedBoolInboxPreservesEveryOrderedQueueAndBothEmptyStates() throws {
        func queue(_ values: [Bool], accepted: Bool = true) -> CanonicalState {
            CanonicalState(bindings: ["hasAccepted": .boolean(accepted), "pending": .tuple(values.map(CanonicalValue.boolean))])
        }
        let states = [queue([], accepted: false), queue([]), queue([false]), queue([true]),
                      queue([false, false]), queue([false, true]), queue([true, false]), queue([true, true])]
        let edges = [
            (0, "put(false)", 2), (0, "put(true)", 3), (1, "put(false)", 2), (1, "put(true)", 3),
            (2, "put(false)", 4), (2, "put(true)", 5), (2, "pop", 1),
            (3, "put(false)", 6), (3, "put(true)", 7), (3, "pop", 1),
            (4, "pop", 2), (5, "pop", 3), (6, "pop", 2), (7, "pop", 3)
        ]
        let actions: [RenderedAction] = [
            .init(sourceName: "put", arguments: [.bool(false)], renderedName: "put(false)"),
            .init(sourceName: "put", arguments: [.bool(true)], renderedName: "put(true)"),
            .init(sourceName: "pop", arguments: [], renderedName: "pop")
        ]
        try compare("Inbox", states: states, edges: edges, actions: actions)
        try compare("Inbox", states: states, edges: edges, actions: actions, control: .blockSinglePop)
        let swapped = [
            RenderedAction(sourceName: "put", arguments: [.bool(false)], renderedName: "put(true)"),
            RenderedAction(sourceName: "put", arguments: [.bool(true)], renderedName: "put(false)"),
            actions[2]
        ]
        try compare("Inbox", states: states, edges: edges, actions: swapped, control: .swapPutLabels)
    }

    @Test func forwardingKeepsEachActionsOwnResult() throws {
        func state(_ result: CanonicalValue?) -> CanonicalState {
            CanonicalState(bindings: [
                "position": .string(result == nil ? "deliver" : "Done"),
                "receiver": .record(["calls": .integer(result == nil ? 0 : 1)]),
                "observedResults": .tuple(result.map { [$0] } ?? [])
            ])
        }
        let cases: [(String, String, Bool?)] = [
            (".ring(loud: true)", "ring", true), (".ring(loud: false)", "ring", false),
            (".mute", "mute", false), (".clear", "clear", nil)
        ]
        for (request, tag, answer) in cases {
            var fields: [String: CanonicalValue] = ["tag": .string(tag)]
            if let answer { fields["values"] = .tuple([.boolean(answer)]) }
            let states = [state(nil), state(.record(fields))]
            let edges = [(0, "deliver", 1), (1, "Terminating", 1)]
            try compare("Exchange", states: states, edges: edges, requestValue: request)
            // Both requests answer false. Only the reply case distinguishes the two targets.
            if request == ".ring(loud: false)" {
                try compare("Exchange", states: states, edges: edges, requestValue: ".mute", control: .substituteMute)
            }
        }
    }
}
