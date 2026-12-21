import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil))
struct CheckedOutputTLCTests {
    struct Event: Decodable, Hashable {
        struct State: Decodable, Hashable {
            struct Binding: Decodable, Hashable { let name: String, tla: String }
            let bindings: [Binding]
            var value: String {
                bindings.sorted { $0.name < $1.name }.map {
                    $0.name + "=" + $0.tla.filter { !$0.isWhitespace }
                }.joined(separator: ",")
            }
        }
        struct Action: Decodable, Hashable {
            let name: String
            let location: String
            let named: Bool
        }
        let resolvedActions: [Action]?
        let reachable: String?
        let type: String
        let state: State?, source: State?, target: State?, action: Action?

        /// TLC may evaluate an edge more than once. Ignore callback order and
        /// seen flags, retaining every binding, label, action location and target.
        static func transitions(in events: [Event]) -> [Event] {
            var seen: Set<Event> = []
            return events.filter { $0.type == "transition" && seen.insert($0).inserted }
        }
    }

    /// Runs the pinned TLC on `model`: its exit status, what it printed, and the graph events file.
    func runTLC(
        _ model: Model, in directory: URL, reaching goal: String? = nil, constants: [String: Int] = [:],
        linked: LinkedEncoding? = nil
    ) throws -> (status: Int32, stdout: String, events: URL) {
        let module = try model.exported(linked: linked)
        let configuration: String
        if let goal {
            configuration = try #require(module.reachability[goal])
        } else {
            configuration = module.configuration
        }
        let root = try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"])
        let name = model.name.tla ?? model.name.swift
        try Data(module.tla.utf8).write(to: directory.appendingPathComponent(name + ".tla"))
        let settings = constants.sorted { $0.key < $1.key }.map { "CONSTANT \($0.key) = \($0.value)\n" }.joined()
        try Data((settings + configuration).utf8).write(to: directory.appendingPathComponent(name + ".cfg"))
        let events = directory.appendingPathComponent("events.jsonl")
        let log = directory.appendingPathComponent("tlc.log")
        try Data().write(to: log)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        #if os(macOS)
        let java = root + "/java-" + arch + "/Contents/Home/bin/java"
        #else
        let java = root + "/java-linux-" + arch + "/bin/java"
        #endif
        process.executableURL = URL(fileURLWithPath: java)
        process.currentDirectoryURL = directory
        process.standardOutput = handle
        process.standardError = handle
        process.arguments = ["-Xmx512m", "-Dswifttla.tlc.graph.path=\(events.path)",
            "-Dswifttla.tlc.graph.run-id=\(UUID().uuidString)", "-Dswifttla.tlc.graph.case-id=\(name)",
            "-cp", root + "/bridge.jar:" + root + "/downloads/stock-tlc/tla2tools.jar", "tlc2.TLC",
            "-dump", "class,org.swifttla.conformance.LosslessStateWriter", "-workers", "1",
            "-config", name + ".cfg", name + ".tla"]
        try process.run()
        process.waitUntilExit()
        return (process.terminationStatus, try String(contentsOf: log, encoding: .utf8), events)
    }

    /// Keep TLC's values and action names. Two bad transfers can still give the right count.
    func graph(
        _ model: Model, count: Int, linked: LinkedEncoding? = nil, projecting stateValue: (Event.State) throws -> String = { $0.value }
    ) throws -> Set<String> {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, events) = try runTLC(model, in: directory, linked: linked)
        let tla = try model.exported(linked: linked).tla
        try #require(status == 0, "\(stdout)\n\(tla)")
        try #require(stdout.contains(" \(count) distinct states found"), "\(stdout)")
        var result: Set<String> = []
        for line in try Data(contentsOf: events).split(separator: 10) {
            let event = try JSONDecoder().decode(Event.self, from: Data(line))
            switch event.type {
            case "initial": result.insert(try stateValue(#require(event.state)))
            case "transition":
                let from = try stateValue(#require(event.source))
                let to = try stateValue(#require(event.target))
                let action = try #require(event.action).name
                result.insert("\(from) -\(action)-> \(to)")
            default: break
            }
        }
        return result
    }

    /// The graph a composed model is held to, in Tests/Fixtures/ComposedGraphs: TLC's graph of the
    /// export here, and the Swift checker's in `ComposedGraphComparisonTests`.
    func composed(_ name: String, _ found: Set<String>) throws -> Set<String> {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ComposedGraphs/\(name).graph")
        return Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
    }

    func sender(_ name: String, replacing original: String = "", with mutant: String = "") throws -> Model {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Semantics/CheckedPayloadFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        // The file also holds models only the Swift checker runs (owned and linked arrays), which the
        // gate refuses; the one named here must be accepted.
        let result = Gate.check(source: input, file: file.path)
        return try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
    }

    @Test func literalContext() throws {
        let start = "requestedEffects=<<>>,sent=FALSE"
        let end = "requestedEffects=<<[empty|->[items|-><<>>,names|-><<>>,status|->\"none\"]]>>,sent=TRUE"
        let model = try sender("EmptySender")
        #expect(try graph(model, count: 2) == Set([start, "\(start) -begin-> \(end)", "\(end) -begin-> \(end)"]))
    }

    @Test func exactArrivals() throws {
        let start = "requestedEffects=<<>>,sent=FALSE"
        let array: Set<String> = [start,
            "\(start) -send-> requestedEffects=<<[send|->[items|-><<1,2>>]]>>,sent=TRUE",
            "\(start) -send-> requestedEffects=<<[send|->[items|-><<2,1>>]]>>,sent=TRUE"]
        let batch: Set<String> = [start,
            "\(start) -send-> requestedEffects=<<[dispatched|->[batch|->[items|-><<1,2>>]]]>>,sent=TRUE",
            "\(start) -send-> requestedEffects=<<[dispatched|->[batch|->[items|-><<2,1>>]]]>>,sent=TRUE"]
        #expect(try graph(sender("ParcelSender"), count: 3) == array)
        #expect(try graph(sender("BatchSender"), count: 3) == batch)
        let mutations = [("Array(items.dropLast())", ["<<1>>", "<<2>>"]),
                         ("items + [items[1]]", ["<<1,2,2>>", "<<2,1,1>>"])]
        for (value, pairs) in mutations {
            let changed = try sender("ParcelSender", replacing: "outputs.send(items: items)", with: "outputs.send(items: \(value))")
            let observed = try graph(changed, count: 3)
            #expect(observed != array)
            #expect(observed == Set([start] + pairs.map {
                "\(start) -send-> requestedEffects=<<[send|->[items|->\($0)]]>>,sent=TRUE"
            }))
        }
    }
}

extension CheckedOutputTLCTests {
    /// The member reader supplies these checked bindings and handler body.
    func routedBatch(linked: Bool) throws -> Model {
        let span = SourceSpan(file: "Batches.swift", utf8: 0..<1)
        let batch = ModelType.Record(name: "Batch", fields: [.init(name: "items", type: .array(.int))])
        let family = ModelType.Enumeration(name: "Shipment", cases: [
            .init(name: "sent", text: "sent", fields: [.init(name: "batch", type: .record(batch))]),
            .init(name: "stop", text: "stop")
        ], effects: true)
        let done = FieldID(0), received = FieldID(1), pending = FieldID(2)
        let output = Expr.local(LocalID(0), .enumeration(family), at: span)
        let payload = try Expr.caseField(output, 0, 0, at: span)
        let handler = OutputRoute.Handler(parameter: LocalID(0), body: [
            .branch(try .isCase(output, 0, at: span), then: [
                .assign(received, try .recordField(payload, 0, at: span), span)
            ], else: [], span)
        ])
        var fields: [Model.Field] = [
            .init(name: Name("done"), type: .bool, start: .value(.bool(false, at: span)), span: span),
            .init(name: Name("received"), type: .array(.int), start: .value(try .arrayLiteral([], of: .int, at: span)), span: span)
        ]
        let route: OutputRoute
        var actions: [Model.Action] = []
        if linked {
            let queue = try OutputRoute.Queue(field: pending, capacity: 1, family: family)
            let empty = try Expr.arrayLiteral([], of: .enumeration(family), at: span)
            fields.append(.init(name: Name("pending"), type: empty.type, start: .value(empty), span: span))
            route = .linked(queue)
            actions.append(.init(name: Name("deliver"), parameters: [], fairness: .none,
                body: try queue.deliver(to: handler, at: span), span: span))
        } else {
            route = .owned(handler)
        }
        let one = Expr.int(1, at: span), two = Expr.int(2, at: span)
        let items = try Expr.conditional(.parameter(ParameterID(0), .bool, at: span),
            .arrayLiteral([two, one], of: .int, at: span), .arrayLiteral([one, two], of: .int, at: span), at: span)
        let message = try Expr.enumCase(family, 0, values: [.record(batch, [items], at: span)], at: span)
        let body: [Stmt] = [
            .when(try .apply(.not, [.field(done, .bool, at: span)], at: span), span),
            .assign(done, .bool(true, at: span), span)
        ] + (try route.emit(message, at: span))
        actions.append(.init(name: Name("send"), parameters: [
            .init(name: Name("reverse"), type: .bool, domain: .wholeType, span: span)
        ], fairness: .none, body: body, span: span))
        return try Model(name: Name(linked ? "LinkedBatch" : "OwnedBatch"), span: span, constants: [], fields: fields,
            locals: [.init(name: Name("output"), type: output.type, span: span)], actions: actions, claims: [])
    }

    @Test func ownedAndQueuedTransfers() throws {
        let owned = "done=FALSE,received=<<>>"
        let linked = "done=FALSE,pending=<<>>,received=<<>>"
        var direct = Set([owned]), queued = Set([linked])
        for pair in ["<<1,2>>", "<<2,1>>"] {
            direct.insert("\(owned) -send-> done=TRUE,received=\(pair)")
            let waiting = "done=TRUE,pending=<<[sent|->[batch|->[items|->\(pair)]]]>>,received=<<>>"
            queued.insert("\(linked) -send-> \(waiting)")
            queued.insert("\(waiting) -deliver-> done=TRUE,pending=<<>>,received=\(pair)")
        }
        #expect(try graph(routedBatch(linked: false), count: 3) == direct)
        let arrivals = try graph(routedBatch(linked: true), count: 5)
        #expect(arrivals == queued)
    }
}

extension CheckedOutputTLCTests {
    @Test func recursiveValuesAndNullaryCases() throws {
        let source = """
        enum Packet: Hashable, Sendable { case data(items: [Int]), stop }
        @Outputs enum Out: Sendable {
            case share(members: Set<Int>, words: [Int: String], packet: Packet, note: String?)
            case stop
        }
        @TLAModel(outputs: Out.self)
        struct Messages {
            private(set) var sent = false
            @Action mutating func send() throws {
                try #when(!sent)
                outputs.share(members: [2, 1], words: [1: "one"], packet: .data(items: [1, 1]), note: nil)
                outputs.stop()
                sent = true
            }
        }
        """
        let result = Gate.check(source: source, file: "Messages.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let start = "requestedEffects=<<>>,sent=FALSE"
        // The outer effect uses its case as a key. The nested Swift enum carries a tag.
        let fields = #"members|->{1,2},words|-><<"one">>,packet|->[tag|->"data",items|-><<1,1>>],note|->None"#
        let end = "requestedEffects=<<[share|->[\(fields)]],[stop|-><<>>]>>,sent=TRUE"
        let arrivals = try graph(model, count: 2)
        #expect(arrivals == Set([start, "\(start) -send-> \(end)"]))
    }
}

extension CheckedOutputTLCTests {
    @Test func overloadedCasesAndArrivalClaims() throws {
        let source = """
        @Outputs enum Out: Sendable { case send(items: [Int]), send(note: String) }
        @TLAModel(outputs: Out.self)
        struct Replies {
            private(set) var stage = 0
            @Action mutating func begin() throws {
                try #when(stage == 0)
                outputs.send(items: [3, 5])
                stage = 1
            }
            @Action mutating func finish() throws {
                try #when(stage == 1)
                outputs.send(note: "ok")
                stage = 2
            }
            @Invariant var exact: Bool { stage != 1 || outputs.send(items: [3, 5]).wasOnlyRequest }
        }
        """
        let result = Gate.check(source: source, file: "Replies.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let start = "requestedEffects=<<>>,stage=0"
        let first = "requestedEffects=<<[send|->[items|-><<3,5>>]]>>,stage=1"
        let last = #"requestedEffects=<<[send|->[note|->"ok"]]>>,stage=2"#
        #expect(try graph(model, count: 3) == Set([start, "\(start) -begin-> \(first)", "\(first) -finish-> \(last)"]))
    }
}
