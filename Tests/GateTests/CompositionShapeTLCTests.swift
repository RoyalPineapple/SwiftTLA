import Crypto
import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// TLC's graph of every composition shape the gate accepts (scripts/composition-shapes.py) is the graph whose digest
/// Tests/Fixtures/CompositionShapes.digests holds, which the Swift checker is held to in Tests/CompositionShapeTests. A
/// shape the gate refuses has no line there. A graph that differs is left in .build/test-diagnostics/composition-shapes.
/// With COMPOSITION_SHAPES_RECORD=1 the test writes TLC's full graphs to the folder COMPOSITION_SHAPES_GRAPHS names
/// instead; CompositionShapeDigestTests then writes their digests (Tests/TESTING.md).
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil))
struct CompositionShapeTLCTests {
    static let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let shapes = tests.appendingPathComponent("CompositionShapeTests/Shapes")
    static let refused = tests.appendingPathComponent("CompositionShapeTests/Refused")
    static let digests = tests.appendingPathComponent("Fixtures/CompositionShapes.digests")
    static let differences = tests.deletingLastPathComponent().appendingPathComponent(".build/test-diagnostics/composition-shapes")
    static let recording = ProcessInfo.processInfo.environment["COMPOSITION_SHAPES_RECORD"] == "1"
    static let graphs = ProcessInfo.processInfo.environment["COMPOSITION_SHAPES_GRAPHS"].map(URL.init(fileURLWithPath:))

    /// Each shape's line in the digests: TLC's states, its edges and the SHA-256 of its graph as text.
    static func held() throws -> [String: (states: Int, edges: Int, tlc: String)] {
        var found: [String: (states: Int, edges: Int, tlc: String)] = [:]
        for line in try String(contentsOf: digests, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            let field = line.split(separator: " ").map(String.init)
            guard field.count >= 5, let states = Int(field[1]), let edges = Int(field[2]) else { continue }
            found[field[0]] = (states, edges, field[3])
        }
        return found
    }

    /// TLC's states, edges and the SHA-256 of `graph` as text, its lines sorted.
    static func digest(_ graph: Set<String>) -> (states: Int, edges: Int, tlc: String) {
        var states: Set<Substring> = []
        var edges = 0
        for line in graph {
            if let arrow = line.range(of: " -"), let tail = line.range(of: "-> ", range: arrow.upperBound..<line.endIndex) {
                states.formUnion([line[..<arrow.lowerBound], line[tail.upperBound...]])
                edges += 1
            } else {
                states.insert(line[...])
            }
        }
        let text = graph.sorted().joined(separator: "\n") + "\n"
        return (states.count, edges, SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    /// Every shape by name with the sources the gate reads for it: a refused shape's file holds everything it uses; a
    /// compiled shape's file is read with the member it holds and the shared Bell and Svc.
    static func all() throws -> [(name: String, sources: [(file: String, source: String)])] {
        let manager = FileManager.default
        func read(_ url: URL) throws -> (file: String, source: String) {
            (url.path, try String(contentsOf: url, encoding: .utf8))
        }
        let shared = try manager.contentsOfDirectory(atPath: shapes.path).sorted()
            .filter { $0 == "Common.swift" || $0.hasPrefix("M_") }
        var found: [(name: String, sources: [(file: String, source: String)])] = []
        for file in try manager.contentsOfDirectory(atPath: shapes.path).sorted()
        where file.hasSuffix(".swift") && !shared.contains(file) {
            let own = try read(shapes.appendingPathComponent(file))
            let used = try shared.filter { $0 == "Common.swift" || own.source.contains(String($0.dropLast(6)) + "(") }
                .map { try read(shapes.appendingPathComponent($0)) }
            found.append((String(file.dropLast(6)), [own] + used))
        }
        for file in try manager.contentsOfDirectory(atPath: refused.path).sorted() where file.hasSuffix(".swift") {
            found.append((String(file.dropLast(6)), [try read(refused.appendingPathComponent(file))]))
        }
        return found.sorted { $0.name < $1.name }
    }

    @Test func tlcGraphsAreTheHeldGraphs() throws {
        let tlc = CheckedOutputTLCTests()
        let shapes = try Self.all()
        #expect(shapes.count == 195)
        var accepted = 0
        let held = try Self.held()
        let folder = try Self.recording ? #require(Self.graphs, "name the folder to record into in COMPOSITION_SHAPES_GRAPHS") : nil
        for shape in shapes {
            let copies = shape.sources[0].source.contains("[MemberID<") ? ["ms": 2] : [:]
            let result = Gate.check(sources: shape.sources, copies: copies)
            let file = folder?.appendingPathComponent(shape.name + ".graph")
            guard let model = result.models.first(where: { $0.name.swift == shape.name }), result.diagnostics.isEmpty else {
                if let file { try? FileManager.default.removeItem(at: file) }
                else { #expect(held[shape.name] == nil, "the gate refuses \(shape.name) but a graph is held: \(result.diagnostics)") }
                continue
            }
            accepted += 1
            let found = try graph(of: model, using: tlc)
            let text = found.sorted().joined(separator: "\n") + "\n"
            if let file {
                try Data(text.utf8).write(to: file)
            } else if let expected = held[shape.name] {
                let digest = Self.digest(found)
                if digest != expected {
                    try? FileManager.default.createDirectory(at: Self.differences, withIntermediateDirectories: true)
                    try? Data(text.utf8).write(to: Self.differences.appendingPathComponent(shape.name + ".tlc.graph"))
                    Issue.record("""
                        \(shape.name): TLC finds \(digest.states) states, \(digest.edges) edges; held \(expected.states) states, \
                        \(expected.edges) edges, and the graphs differ. TLC's graph is in .build/test-diagnostics/composition-shapes.
                        """)
                }
            } else {
                Issue.record("the gate accepts \(shape.name) but no graph is held")
            }
        }
        #expect(accepted == 126, "the gate accepts \(accepted) shapes; update the receipt in scripts/check-semantic-probes.py")
        print("Semantic probe · composition-shapes · TLC=\(accepted) of \(shapes.count) shapes accepted, each graph the held graph")
    }

    /// TLC's graph of the export: each start state and each edge, without the stutter TLC writes at a finished state.
    func graph(of model: Model, using tlc: CheckedOutputTLCTests) throws -> Set<String> {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, events) = try tlc.runTLC(model, in: directory)
        // A deadlock is a finding of the shape (AW_PNN), not a failure of the export: TLC stops after the full graph.
        try #require(status == 0 || stdout.contains("Deadlock reached"), "\(model.name.swift): \(stdout)")
        var result: Set<String> = []
        for line in try Data(contentsOf: events).split(separator: 10) {
            let event = try JSONDecoder().decode(CheckedOutputTLCTests.Event.self, from: Data(line))
            switch event.type {
            case "initial": result.insert(try #require(event.state).value)
            case "transition":
                let action = try #require(event.action).name
                if action == "Terminating" { continue }
                result.insert("\(try #require(event.source).value) -\(action)-> \(try #require(event.target).value)")
            default: break
            }
        }
        return result
    }
}
