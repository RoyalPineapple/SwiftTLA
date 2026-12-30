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
        linked: LinkedEncoding? = nil, comparison: Bool = false, heap: String = "512m", configurationOverride: String? = nil
    ) throws -> (status: Int32, stdout: String, events: URL) {
        let module = comparison ? try model.exportedForComparison() : try model.exported(linked: linked)
        let configuration: String
        if let configurationOverride {
            configuration = configurationOverride
        } else if let goal {
            configuration = try #require(module.reachability[goal])
        } else {
            configuration = module.configuration
        }
        // The comparison export guards each path by its assertions. Without its invariants or a deadlock check TLC
        // explores the whole graph, past a state where an assertion fails.
        let checked = !comparison ? configuration
            : configuration.split(separator: "\n").filter { !$0.hasPrefix("INVARIANT") && !$0.hasPrefix("CHECK_DEADLOCK") }
                .joined(separator: "\n") + "\nCHECK_DEADLOCK FALSE\n"
        let root = try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"])
        let name = model.name.tla ?? model.name.swift
        try Data(module.tla.utf8).write(to: directory.appendingPathComponent(name + ".tla"))
        let settings = constants.sorted { $0.key < $1.key }.map { "CONSTANT \($0.key) = \($0.value)\n" }.joined()
        try Data((settings + checked).utf8).write(to: directory.appendingPathComponent(name + ".cfg"))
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
        process.arguments = ["-Xmx" + heap, "-Dswifttla.tlc.graph.path=\(events.path)",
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
        _ model: Model, count: Int, linked: LinkedEncoding? = nil, comparison: Bool = false,
        configurationOverride: String? = nil,
        projecting stateValue: (Event.State) throws -> String = { $0.value }
    ) throws -> Set<String> {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, events) = try runTLC(model, in: directory, linked: linked, comparison: comparison,
            configurationOverride: configurationOverride)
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
            .appendingPathComponent("CheckFixtures/CheckedPayloadFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        // The file also holds models only the Swift checker runs (owned and linked arrays), which the
        // gate refuses; the one named here must be accepted.
        let result = Gate.check(source: input, file: file.path)
        return try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
    }

    /// Each step leaves TLC's 32-bit integers from Int32.min. The export writes the model in words, so TLC
    /// checks it instead of stopping with "Overflow when computing".
    @Test(arguments: ["abs(value)", "value / -1", "-value"])
    func stepsPastTheThirtyTwoBitBoundaryAreCheckedInWords(_ step: String) throws {
        let model = try GateTests.model("""
            @TLAModel struct Narrow {
                private(set) var value = -2147483648
                @Action mutating func overflow() { value = \(step) }
            }
            """)
        #expect(try model.exported().tla.contains("INT64"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, _) = try runTLC(model, in: directory)
        #expect(status == 0, "\(stdout)")
        #expect(!stdout.contains("Overflow when computing"), "\(stdout)")
    }

    /// Each array loop binds its own position, so nested loops and a membership test inside one are valid TLA+.
    @Test func nestedArrayLoopsBindTheirOwnPositions() throws {
        let model = try GateTests.model("""
            @TLAModel struct NestedLoops {
                private(set) var xs = [1, 2]
                private(set) var ys = [10, 20]
                private(set) var sums: [[Int]] = []
                private(set) var found: [Bool] = []
                private(set) var chained: [Int] = []
                private(set) var hit = false
                @Action mutating func fill() {
                    sums = xs.map { x in ys.map { y in x + y } }
                    found = xs.map { x in ys.contains(x * 10) }
                    chained = xs.map { $0 + 1 }.map { $0 * 2 }
                    hit = xs.map { $0 + 1 }.contains(3)
                }
            }
            """)
        let filled = "chained=<<4,6>>,found=<<TRUE,TRUE>>,hit=TRUE,sums=<<<<11,21>>,<<12,22>>>>,xs=<<1,2>>,ys=<<10,20>>"
        let start = "chained=<<>>,found=<<>>,hit=FALSE,sums=<<>>,xs=<<1,2>>,ys=<<10,20>>"
        #expect(try graph(model, count: 2) == [start, "\(start) -fill-> \(filled)", "\(filled) -fill-> \(filled)"])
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
    func routedBatches() throws -> (owned: Model, linked: Model) {
        let source = """
            @TLAModel
            struct BatchSender {
                @Outputs enum Output: Sendable { case sent(batch: BatchSender.Batch), stop }

                struct Batch: Hashable, Sendable { let items: [Int] }
                private(set) var done = false
                @Action mutating func send(reverse: Bool) throws {
                    try #when(!done)
                    let items = reverse ? [2, 1] : [1, 2]
                    let batch = Batch(items: items)
                    done = true
                    outputs.sent(batch: batch)
                }
            }
            @TLAModel struct OwnedBatch {
                @Owned private(set) var sender = BatchSender()
                private(set) var received: [Int] = []
                @Action mutating func send(reverse: Bool) throws {
                    try sender.send(reverse: reverse)
                }
                @Outputs(of: \\Self.sender)
                private mutating func senderSaid(_ output: BatchSender.Output) {
                    switch output {
                    case .sent(let batch): received = batch.items
                    case .stop: break
                    }
                }
            }
            @TLAModel struct LinkedBatch {
                @Linked var sender = BatchSender()
                private(set) var received: [Int] = []
                private(set) var requested = false
                @Action mutating func send(reverse: Bool) throws {
                    try #when(!requested)
                    try $sender.send(.send(reverse: reverse))
                    requested = true
                }
                @Outputs(of: \\Self.$sender)
                private mutating func senderSaid(_ output: BatchSender.Output) {
                    switch output {
                    case .sent(let batch): received = batch.items
                    case .stop: break
                    }
                }
            }
            """
        let result = Gate.check(source: source, file: "Batches.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return (try #require(result.models.first { $0.name.swift == "OwnedBatch" }),
                try #require(result.models.first { $0.name.swift == "LinkedBatch" }))
    }

    @Test func ownedAndQueuedTransfers() throws {
        let models = try routedBatches()
        let owned = "received=<<>>,sender=[done|->FALSE]"
        func linked(_ received: String, _ requested: String, _ done: String, _ inbox: String, _ outbox: String) -> String {
            "received=\(received),requested=\(requested),sender=[done|->\(done)],sender_inbox=\(inbox),sender_outbox=\(outbox)"
        }
        let start = linked("<<>>", "FALSE", "FALSE", "<<>>", "<<>>")
        var direct = Set([owned]), queued = Set([start])
        // Both argument values produce distinct payloads, and the linked send,
        // service transition and delivery occur in three separate steps.
        for (reverse, pair) in [("FALSE", "<<1,2>>"), ("TRUE", "<<2,1>>")] {
            direct.insert("\(owned) -send-> received=\(pair),sender=[done|->TRUE]")
            let inbox = linked("<<>>", "TRUE", "FALSE", "<<[send|->[reverse|->\(reverse)]]>>", "<<>>")
            let outbox = linked("<<>>", "TRUE", "TRUE", "<<>>", "<<[sent|->[batch|->[items|->\(pair)]]]>>")
            let arrived = linked(pair, "TRUE", "TRUE", "<<>>", "<<>>")
            queued.insert("\(start) -send-> \(inbox)")
            queued.insert("\(inbox) -sender_receive-> \(outbox)")
            queued.insert("\(outbox) -senderSaid-> \(arrived)")
        }
        #expect(try graph(models.owned, count: 3) == direct)
        #expect(try graph(models.linked, count: 7) == queued)
    }
}

extension CheckedOutputTLCTests {
    @Test func recursiveValuesAndNullaryCases() throws {
        let source = """
        enum Packet: Hashable, Sendable { case data(items: [Int]), stop }
        @TLAModel
        struct Messages {
            @Outputs enum Output: Sendable {
                case share(members: Set<Int>, words: [Int: String], packet: Packet, note: String?)
                case stop
            }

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
    @Test func distinctCasesAndArrivalClaims() throws {
        let source = """
        @TLAModel
        struct Replies {
            @Outputs enum Output: Sendable { case send(items: [Int]), reply(note: String) }

            private(set) var stage = 0
            @Action mutating func begin() throws {
                try #when(stage == 0)
                outputs.send(items: [3, 5])
                stage = 1
            }
            @Action mutating func finish() throws {
                try #when(stage == 1)
                outputs.reply(note: "ok")
                stage = 2
            }
            @Invariant var exact: Bool { stage != 1 || lastOutputs == [.send(items: [3, 5])] }
        }
        """
        let result = Gate.check(source: source, file: "Replies.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let start = "requestedEffects=<<>>,stage=0"
        let first = "requestedEffects=<<[send|->[items|-><<3,5>>]]>>,stage=1"
        let last = #"requestedEffects=<<[reply|->[note|->"ok"]]>>,stage=2"#
        #expect(try graph(model, count: 3) == Set([start, "\(start) -begin-> \(first)", "\(first) -finish-> \(last)"]))
    }
}
