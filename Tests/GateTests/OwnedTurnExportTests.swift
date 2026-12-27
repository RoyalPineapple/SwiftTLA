import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil))
struct OwnedTurnExportTests {
    enum Scenario: String, CaseIterable, Sendable {
        case bare = "Outer"
        case baseline = "Witness"
        case droppedSecond, reversed, extraAtReset

        var model: String { self == .bare ? "Outer" : "Witness" }

        // Mutate only Outer's public calls. Both accumulators still reach 12.
        func source(_ fixture: String) throws -> String {
            var subject = fixture
            func replaceLast(_ original: String, with change: String) throws {
                let site = try #require(subject.range(of: original, options: .backwards))
                try #require(subject[..<site.lowerBound].contains("public struct Outer {"))
                subject.replaceSubrange(site, with: change)
            }
            switch self {
            case .bare: return subject
            case .baseline: break
            case .droppedSecond:
                try replaceLast("outputs.second()", with: "")
            case .reversed:
                try replaceLast("outputs.first()", with: "outputs.second()")
                try replaceLast("outputs.second()", with: "outputs.first()")
            case .extraAtReset:
                try replaceLast("try middle.reset()", with: "try middle.reset()\n        outputs.first()")
            }
            return subject + "\n" + OwnedTurnExportTests.witness
        }
    }

    // Only the handler records events. The third slot detects excess output and
    // bounds the observer even if an internal turn keeps emitting. A refusing
    // member must be called before any write, so discard the old prefix after it returns.
    private static let witness = #"""
        @TLAModel
        struct Witness {
            @Owned private(set) var outer = Outer()
            private(set) var events: [Int] = []

            @Action mutating func start() throws {
                let before = events.count
                try outer.start()
                events = Array(events.suffix(events.count - before))
            }

            @Action mutating func reset() throws {
                let before = events.count
                try outer.reset()
                events = Array(events.suffix(events.count - before))
            }

            @Outputs(of: \Self.outer)
            private mutating func receive(_ output: Outer.Output) {
                switch output {
                case .first:
                    if events.count < 3 { events.append(1) }
                case .second:
                    if events.count < 3 { events.append(2) }
                }
            }
        }
        """#

    /// One row per actual callback. Keep duplicate transitions and explicit self-loops.
    private func compare(_ file: URL, scenario: Scenario, tla: String) throws {
        let observer = scenario != .bare
        let finish = observer ? "outer_middle_leaf_finish" : "middle_leaf_finish"
        let spec = try #require(tla.split(separator: "\n").first { $0.hasPrefix("Spec == ") })
        #expect(spec == "Spec == Init /\\ [][Next]_vars /\\ WF_vars(\(finish))")
        func state(_ phase: Int, batch: String = "<<>>") -> String {
            let code = phase == 2 ? 12 : 0
            let leaf = "[phase|->\(phase),position|->\"finish\"]"
            if observer {
                return "events=\(batch),outer=[middle|->[leaf|->\(leaf),code|->\(code)],code|->\(code)]"
            }
            return "code=\(code),middle=[code|->\(code),leaf|->\(leaf)]"
        }
        func graph(finished: String, reset: String) -> [String] {
            let ready = state(0)
            let waiting = state(1)
            let done = state(2, batch: finished)
            let again = state(0, batch: reset)
            var graph = [ready, "\(ready) start \(waiting)", "\(waiting) \(finish) \(done)", "\(done) reset \(again)"]
            // An output at reset creates a second concrete representative of phase zero.
            if again != ready { graph.append("\(again) start \(waiting)") }
            return graph.sorted()
        }
        var rows: [String] = []
        for line in try Data(contentsOf: file).split(separator: 10) {
            let event = try JSONDecoder().decode(CheckedOutputTLCTests.Event.self, from: Data(line))
            switch event.type {
            case "initial": rows.append(try #require(event.state).value)
            case "transition":
                let source = try #require(event.source).value
                let target = try #require(event.target).value
                let action = try #require(event.action)
                #expect(action.named)
                #expect(event.resolvedActions?.map(\.name) == [action.name])
                rows.append("\(source) \(action.name) \(target)")
            case "header", "footer": break
            case "unsupported":
                let fields = try #require(try JSONSerialization.jsonObject(with: Data(line)) as? [String: Any])
                #expect(fields["callback"] as? String == "writeState.visualization")
                #expect(fields["reason"] as? String == "callback has no Action identity: STUTTERING")
            default: Issue.record("Unexpected callback \(event.type)")
            }
        }
        let baseline = graph(finished: "<<1,2>>", reset: "<<>>")
        let observed = rows.sorted()
        switch scenario {
        case .bare, .baseline:
            try #require(observed == baseline)
        case .droppedSecond:
            try #require(observed != baseline)
            try #require(observed == graph(finished: "<<1>>", reset: "<<>>"))
        case .reversed:
            try #require(observed != baseline)
            try #require(observed == graph(finished: "<<2,1>>", reset: "<<>>"))
        case .extraAtReset:
            try #require(observed != baseline)
            try #require(observed == graph(finished: "<<1,2>>", reset: "<<1>>"))
        }
    }

    @Test(arguments: Scenario.allCases)
    func exportedGraph(_ scenario: Scenario) throws {
        let name = scenario.model
        let environment = ProcessInfo.processInfo.environment
        let fixtureFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/OwnedTurn.swift")
        let evidence = environment["OWNED_EVIDENCE"]
        let root = evidence.map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent(scenario.rawValue)
        defer { if evidence == nil { try? FileManager.default.removeItem(at: root) } }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fixture = try String(contentsOfFile: environment["OWNED_FIXTURE"] ?? fixtureFile.path, encoding: .utf8)
        let source = try scenario.source(fixture)
        let file = directory.appendingPathComponent("OwnedTurn.swift")
        try Data(source.utf8).write(to: file)
        let checked = Gate.check(source: source, file: file.path)
        let diagnostics = checked.diagnostics.map(\.message).joined(separator: "\n")
        try Data(diagnostics.utf8).write(to: directory.appendingPathComponent("gate.log"))
        try #require(checked.diagnostics.isEmpty, "\(diagnostics)")
        let model = try #require(checked.models.first { $0.name.swift == name })
        let module = try model.exported()
        try Data(module.names.utf8).write(to: directory.appendingPathComponent("names.json"))
        let runner = CheckedOutputTLCTests()
        let (status, log, events) = try runner.runTLC(model, in: directory)
        try #require(status == 0, "\(log)")
        try compare(events, scenario: scenario, tla: module.tla)
        if name == "Outer" {
            let probe = directory.appendingPathComponent("reach")
            try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: false)
            let (exit, trace, _) = try runner.runTLC(model, in: probe, reaching: "finished")
            try #require(exit != 0 && trace.contains("Invariant finished_unreached is violated"), "\(trace)")
        }
        try Data("pass\n".utf8).write(to: directory.appendingPathComponent("verdict"))
    }
}
