import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// TLC's graph of every composition shape the gate accepts (scripts/composition-shapes.py) is the graph held in
/// Tests/Fixtures/CompositionShapes, which the Swift checker is held to in Tests/CompositionShapeTests. A shape the
/// gate refuses has no graph there. With COMPOSITION_SHAPES_RECORD=1 the test writes the graphs instead.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil))
struct CompositionShapeTLCTests {
    static let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let shapes = tests.appendingPathComponent("CompositionShapeTests/Shapes")
    static let refused = tests.appendingPathComponent("CompositionShapeTests/Refused")
    static let graphs = tests.appendingPathComponent("Fixtures/CompositionShapes")
    static let recording = ProcessInfo.processInfo.environment["COMPOSITION_SHAPES_RECORD"] == "1"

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
        for shape in shapes {
            let copies = shape.sources[0].source.contains("[MemberID<") ? ["ms": 2] : [:]
            let result = Gate.check(sources: shape.sources, copies: copies)
            let file = Self.graphs.appendingPathComponent(shape.name + ".graph")
            let held = FileManager.default.fileExists(atPath: file.path)
            guard let model = result.models.first(where: { $0.name.swift == shape.name }), result.diagnostics.isEmpty else {
                if Self.recording { try? FileManager.default.removeItem(at: file) }
                else { #expect(!held, "the gate refuses \(shape.name) but a graph is held: \(result.diagnostics)") }
                continue
            }
            accepted += 1
            let found = try graph(of: model, using: tlc)
            if Self.recording {
                try Data((found.sorted().joined(separator: "\n") + "\n").utf8).write(to: file)
            } else {
                #expect(held, "the gate accepts \(shape.name) but no graph is held")
                guard held else { continue }
                let expected = Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
                #expect(found == expected, "\(shape.name): only TLC \(found.subtracting(expected).sorted())")
            }
        }
        #expect(accepted == 147, "the gate accepts \(accepted) shapes; update the receipt in scripts/check-semantic-probes.py")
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
