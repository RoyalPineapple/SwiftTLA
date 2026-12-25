@testable import SwiftTLA
import Foundation
import Testing

/// Local review harness (not for commit): the composer's graph of each linked-copies shape, over the generated
/// conformance with every input, held strictly to TLC's graph of this line's export (STRICT704_GRAPHS/<name>.graph).
struct Strict704Case: Sendable, CustomTestStringConvertible {
    let name: String
    let run: @Sendable () throws -> String
    var testDescription: String { name }
    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String, copies: [String: Int], extra: [Spec.Model._Action] = [])
    where Spec.Model: _LinkedComposable, Spec.Model._Action == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        run = {
            let start = try #require(try SystemMachine<Spec>.initialMachines(copies: copies).first)
            let inputs = try start.withIDPools {
                try Spec.inputs(at: start.snapshot.members, configuration: start.snapshot.configuration).map(\.action)
            }
            guard let composition = LinkedComposition(composing: try start._systemModel(), inputs: (inputs + extra).map(Spec.Model._linkedInput))
            else { return "\(name) composer-refuses" }
            let g = composition.explore()
            let records = g.states.map(composition.formal)
            let edges = g.edges.map { (from: $0.from, step: $0.step, to: $0.to) }
            let dir = ProcessInfo.processInfo.environment["STRICT704_GRAPHS"] ?? "/tmp/g704"
            let file = URL(fileURLWithPath: dir).appendingPathComponent(name + ".graph")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return "\(name) no-TLC-graph" }
            let held = Set(text.split(separator: "\n").map(String.init))
            let mine = StrictShapeGraph(composed: records, starts: Set(g.starts), edges: edges, detail: .contents)
            let theirs = try StrictShapeGraph(held: held, detail: .contents)
            let lengths = StrictShapeGraph(composed: records, starts: Set(g.starts), edges: edges, detail: .lengths)
                .mismatch(with: try StrictShapeGraph(held: held, detail: .lengths))
            func blind(_ x: StrictShapeGraph) -> StrictShapeGraph {
                StrictShapeGraph(states: x.states, starts: x.starts, edges: Set(x.edges.map { .init(from: $0.from, label: "", to: $0.to) }), ids: x.ids)
            }
            let strict = mine.mismatch(with: theirs)
            let unlabelled = blind(mine).mismatch(with: blind(theirs))
            let labels = Set(edges.map { StrictShapeGraph.name(of: $0.step) }).sorted()
            return "\(name) composer=\(g.states.count)/\(Set(mine.edges).count) tlc=\(theirs.states.count)/\(theirs.edges.count) "
                + "strict=\(strict ?? "matches") unlabelled=\(unlabelled ?? "matches") lengths=\(lengths ?? "matches") "
                + "unaccepted=\(g.unaccepted.count) stuck=\(g.stuck.count) overfilled=\(g.overfilled.count) labels=\(labels)"
        }
    }
}

@Suite("Strict 704 linked copies")
struct Strict704Tests {
    static let cases: [Strict704Case] = [
        .init(T_LC_NNN._SwiftTLASystem.self, "T_LC_NNN", copies: ["ms": 2]),
        .init(T_LC_NNS._SwiftTLASystem.self, "T_LC_NNS", copies: ["ms": 2]),
        .init(T_LC_PNA._SwiftTLASystem.self, "T_LC_PNA", copies: ["ms": 2]),
        .init(T_LC_PNN._SwiftTLASystem.self, "T_LC_PNN", copies: ["ms": 2]),
        .init(T_LC_PNS._SwiftTLASystem.self, "T_LC_PNS", copies: ["ms": 2]),
        .init(WL_LC_NNN._SwiftTLASystem.self, "WL_LC_NNN", copies: ["p.ms": 2]),
        .init(WL_LC_NNS._SwiftTLASystem.self, "WL_LC_NNS", copies: ["p.ms": 2]),
        .init(WL_LC_PNA._SwiftTLASystem.self, "WL_LC_PNA", copies: ["p.ms": 2]),
        .init(WL_LC_PNN._SwiftTLASystem.self, "WL_LC_PNN", copies: ["p.ms": 2]),
        .init(WL_LC_PNS._SwiftTLASystem.self, "WL_LC_PNS", copies: ["p.ms": 2]),
        .init(WO_LC_NNN._SwiftTLASystem.self, "WO_LC_NNN", copies: ["p.ms": 2]),
        .init(WO_LC_NNS._SwiftTLASystem.self, "WO_LC_NNS", copies: ["p.ms": 2]),
        .init(WO_LC_PNA._SwiftTLASystem.self, "WO_LC_PNA", copies: ["p.ms": 2]),
        .init(WO_LC_PNN._SwiftTLASystem.self, "WO_LC_PNN", copies: ["p.ms": 2]),
        .init(WO_LC_PNS._SwiftTLASystem.self, "WO_LC_PNS", copies: ["p.ms": 2]),
        .init(H_Poke._SwiftTLASystem.self, "H_Poke", copies: ["ms": 2], extra: [.poke(id: .init(number: 1)), .poke(id: .init(number: 2))]),
        .init(H_Ask._SwiftTLASystem.self, "H_Ask", copies: ["ms": 2], extra: [.cycle(id: .init(number: 1)), .cycle(id: .init(number: 2))]),
        .init(H_Ask2._SwiftTLASystem.self, "H_Ask2", copies: ["ms": 2]),
        .init(G_Ping._SwiftTLASystem.self, "G_Ping", copies: ["ms": 2], extra: [.poke(id: .init(number: 1)), .poke(id: .init(number: 2))]),
        .init(G_PingT._SwiftTLASystem.self, "G_PingT", copies: ["ms": 2], extra: [.poke(id: .init(number: 1)), .poke(id: .init(number: 2))]),
        .init(G_LPingT._SwiftTLASystem.self, "G_LPingT", copies: [:]),
    ]
    @Test(arguments: cases)
    func compare(_ c: Strict704Case) throws {
        let skip = (ProcessInfo.processInfo.environment["STRICT704_SKIP"] ?? "").split(separator: ",").map(String.init)
        if skip.contains(c.name) { return }
        let start = ProcessInfo.processInfo.environment["STRICT704_REPORT"] ?? "/tmp/strict704.txt"
        let h0 = FileHandle(forWritingAtPath: start) ?? { FileManager.default.createFile(atPath: start, contents: nil); return FileHandle(forWritingAtPath: start)! }()
        h0.seekToEndOfFile(); h0.write(Data("START \(c.name)\n".utf8)); h0.closeFile()
        let line: String
        do { line = try c.run() } catch { line = "\(c.name) error \(error)" }
        let path = ProcessInfo.processInfo.environment["STRICT704_REPORT"] ?? "/tmp/strict704.txt"
        let handle = FileHandle(forWritingAtPath: path) ?? { FileManager.default.createFile(atPath: path, contents: nil); return FileHandle(forWritingAtPath: path)! }()
        handle.seekToEndOfFile(); handle.write(Data((line + "\n").utf8)); handle.closeFile()
    }
}

@Suite("App 704")
struct App704Tests {
    @Test func pokes() async {
        var t: [String: Int] = [:]
        for _ in 0..<300 { t[await appRun704([.add(1), .poke(1), .poke(1)]), default: 0] += 1 }
        var u: [String: Int] = [:]
        for _ in 0..<300 { u[await appRun704([.add(1), .poke(1)]), default: 0] += 1 }
        let line = "APP add,poke,poke x300: \(t)\nAPP add,poke x300: \(u)\n"
        let path = ProcessInfo.processInfo.environment["STRICT704_REPORT"] ?? "/tmp/strict704.txt"
        let handle = FileHandle(forWritingAtPath: path) ?? { FileManager.default.createFile(atPath: path, contents: nil); return FileHandle(forWritingAtPath: path)! }()
        handle.seekToEndOfFile(); handle.write(Data(line.utf8)); handle.closeFile()
    }
}
