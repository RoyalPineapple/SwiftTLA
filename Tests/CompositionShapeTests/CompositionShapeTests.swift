import Crypto
import Foundation
@testable import SwiftTLA
import SwiftTLACompiler
import Testing

/// Why a shape does not work yet. A shape with no gap must work: its Swift checker graph is TLC's graph of its export,
/// state for state and edge for edge. A shape with a gap must still fail in the listed way, so a fix that closes a gap
/// fails this test until the gap is removed from scripts/composition-shapes.py.
enum Gap: Sendable {
    /// The macro refuses a member that has its own process and an owned member of its own.
    case ownProcessBesideOwnedMember
    /// A process awaits an action that returns a value of a model that holds members; the generated Swift does not
    /// type-check. Held by the list only: this test cannot see a compile error.
    case awaitedActionOfModelWithMembers
    /// The runtime builds copies only of models without members of their own (`copiesNotBuilt`).
    case copiesThatHoldMembers
    /// The runtime builds these copies, but the gate refuses them, so there is no TLC graph to hold them to.
    case gateRefusesCopiesThatHoldMembers
}

struct CompiledShape: Sendable, CustomTestStringConvertible {
    let name: String
    /// The bound of the shape's copies, by their path from the top model, as `#check(copies:)` names them.
    let copies: [String: Int]?
    let gap: Gap?
    /// The Swift checker's graph, explored by `#check`'s own search with every copy bound to `copies`.
    let graph: @Sendable ([String: Int]?) throws -> ShapeGraph
    /// Runs the shape with `runtime` from every start of the check, once per seed, and confirms every step against the
    /// check's own graph (`RunsStayInCheckTests`).
    let confirmRuns: @Sendable (_ seeds: [UInt64], _ runtime: Runtime) async throws -> RunVerdict
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_ machine: SystemMachine<Spec>.Type, _ name: String, copies: [String: Int]? = nil, gap: Gap? = nil)
    where SystemMachine<Spec>.Property: CaseIterable, Spec.Configuration == EmptyModelConfiguration,
        SystemMachine<Spec>.Gateway == NoServices {
        self.name = name
        self.copies = copies
        self.gap = gap
        @Sendable func explore(_ copies: [String: Int]?) throws -> (starts: [SystemMachine<Spec>], graph: ReachabilityGraph<SystemMachine<Spec>>) {
            typealias M = SystemMachine<Spec>
            let starts = try M.initialMachines(copies: copies ?? [:])
            let report = try CheckRequest<M>(name, checking: [], deadlock: nil,
                starts: { _ in .init(states: starts, failures: []) })
                .checkReport(maximumStates: 100_000)
            guard case .exhausted(let graph) = report.outcome else { throw Unfinished(description: "\(report)") }
            return (starts, graph)
        }
        confirmRuns = { seeds, runtime in
            let (starts, graph) = try explore(copies)
            return try await RunsStayInCheck.confirm(CheckedGraph(graph), starts: starts, seeds: seeds, runtime: runtime)
        }
        graph = { copies in
            typealias M = SystemMachine<Spec>
            let graph = try explore(copies).graph
            var index: [M.Snapshot: Int] = [:]
            var states: [[String]] = []
            func node(_ snapshot: M.Snapshot) throws -> Int {
                if let known = index[snapshot] { return known }
                index[snapshot] = states.count
                states.append(ShapeGraph.observe(swift: try graph.formalProjection(of: snapshot)))
                return states.count - 1
            }
            var edges: [(Int, Int)] = []
            var starts: Set<Int> = []
            for start in graph.initialStates { starts.insert(try node(start)) }
            for (source, targets) in graph.transitions {
                let from = try node(source)
                for edge in targets { edges.append((from, try node(edge.target))) }
            }
            return ShapeGraph(states: states, starts: starts, edges: edges)
        }
    }
}

struct RefusedShape: Sendable, CustomTestStringConvertible {
    let name: String
    let gap: Gap
    init(_ name: String, gap: Gap) { self.name = name; self.gap = gap }
    var testDescription: String { name }
}

struct Unfinished: Error, CustomStringConvertible { let description: String }

enum ShapeFiles {
    static let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    static let shapes = tests.appendingPathComponent("Shapes")
    static let refused = tests.appendingPathComponent("Refused")
    static let digestFile = tests.deletingLastPathComponent().appendingPathComponent("Fixtures/CompositionShapes.digests")
    /// TLC's full graphs, one `<name>.graph` each, when COMPOSITION_SHAPES_GRAPHS names a folder of them.
    static let fullGraphs = ProcessInfo.processInfo.environment["COMPOSITION_SHAPES_GRAPHS"].map(URL.init(fileURLWithPath:))
    /// Where a shape whose graph differs from TLC's leaves the Swift graph; CI keeps .build/test-diagnostics.
    static let differences = tests.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".build/test-diagnostics/composition-shapes")

    static let digests: [String: ShapeDigest] = (try? ShapeDigest.read(digestFile)) ?? [:]

    /// TLC's full graph of the shape's export, without TLC's stutter at a finished state, from the folder that
    /// COMPOSITION_SHAPES_GRAPHS names. Nil when no folder is named or it holds no graph of the shape.
    static func golden(_ name: String) throws -> Set<String>? {
        guard let file = fullGraphs?.appendingPathComponent(name + ".graph"),
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        return Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
    }

    /// Leaves `graph`, the Swift side of a shape that differs, for the diagnostics CI uploads.
    static func keep(_ graph: ShapeGraph, of name: String) {
        try? FileManager.default.createDirectory(at: differences, withIntermediateDirectories: true)
        try? Data(graph.canonicalForm.utf8).write(to: differences.appendingPathComponent(name + ".swift.shape"))
    }
}

/// One line of Tests/Fixtures/CompositionShapes.digests: what TLC found for one shape the gate accepts.
struct ShapeDigest: Equatable {
    /// Distinct states and edge lines in TLC's graph.
    var states: Int
    var edges: Int
    /// SHA-256 of TLC's graph as text: its lines sorted, each start state and each edge with its step's name, as
    /// `CompositionShapeTLCTests` writes it.
    var tlc: String
    /// SHA-256 of `ShapeGraph.canonicalForm` of TLC's graph: equal for two graphs exactly when they are isomorphic.
    var shape: String

    init(states: Int, edges: Int, tlc: String, shape: String) {
        self.states = states; self.edges = edges; self.tlc = tlc; self.shape = shape
    }

    /// The digest of TLC's full graph.
    init(graph lines: Set<String>) throws {
        let text = lines.sorted().joined(separator: "\n") + "\n"
        let edgeLines = lines.filter { $0.contains(" -") && $0.contains("-> ") }
        let states = Set(lines.flatMap { line -> [String] in
            guard let arrow = line.range(of: " -"), let tail = line.range(of: "-> ", range: arrow.upperBound..<line.endIndex)
            else { return [line] }
            return [String(line[..<arrow.lowerBound]), String(line[tail.upperBound...])]
        })
        self.init(states: states.count, edges: edgeLines.count, tlc: Self.sha256(text),
                  shape: Self.sha256(try ShapeGraph(held: lines).canonicalForm))
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func read(_ file: URL) throws -> [String: ShapeDigest] {
        var found: [String: ShapeDigest] = [:]
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            let field = line.split(separator: " ").map(String.init)
            guard field.count >= 5, let states = Int(field[1]), let edges = Int(field[2]) else { continue }
            found[field[0]] = ShapeDigest(states: states, edges: edges, tlc: field[3], shape: field[4])
        }
        return found
    }

    static let header = """
        # One line per composition shape the gate accepts: its name, the states and edges of TLC's graph of its export,
        # the SHA-256 of that graph as text (lines sorted, starts and step names included), and the SHA-256 of its
        # ShapeGraph canonical form. Written by CompositionShapeDigestTests from TLC's full graphs (Tests/TESTING.md).
        """

    var line: String { "\(states) \(edges) \(tlc) \(shape)" }
}

@Suite("Every composition shape works, or fails the listed way")
struct CompositionShapeTests {
    @Test(arguments: compiledShapes)
    func compiledShape(_ shape: CompiledShape) throws {
        switch shape.gap {
        case nil:
            let digest = try #require(ShapeFiles.digests[shape.name],
                "no TLC graph for \(shape.name): the gate refuses it, so it has a gap")
            let found = try shape.graph(shape.copies)
            if let lines = try ShapeFiles.golden(shape.name) {
                // A folder of full graphs is named: say which states differ.
                let expected = try ShapeGraph(held: lines)
                #expect(try ShapeDigest(graph: lines) == digest, "\(shape.name): the named folder's graph is not the held one")
                let swiftStates = Set(found.states.map { $0.joined(separator: " ") })
                let tlcStates = Set(expected.states.map { $0.joined(separator: " ") })
                #expect(found.isIsomorphic(to: expected), """
                    \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
                    TLC \(expected.states.count) states, \(expected.edgeCount) edges
                    only Swift \(swiftStates.subtracting(tlcStates).sorted().prefix(3))
                    only TLC \(tlcStates.subtracting(swiftStates).sorted().prefix(3))
                    """)
            } else if ShapeDigest.sha256(found.canonicalForm) != digest.shape {
                ShapeFiles.keep(found, of: shape.name)
                Issue.record("""
                    \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; TLC \(digest.states) states, \
                    \(digest.edges) edges, and the graphs differ. Name a folder of TLC's full graphs in \
                    COMPOSITION_SHAPES_GRAPHS to see the states that differ.
                    """)
            }
        case .copiesThatHoldMembers:
            do {
                _ = try shape.graph(shape.copies)
                Issue.record("\(shape.name) now builds its copies: remove its gap")
            } catch {
                #expect("\(error)".contains("copiesNotBuilt"), "\(shape.name): \(error)")
            }
        case .gateRefusesCopiesThatHoldMembers:
            #expect(ShapeFiles.digests[shape.name] == nil, "the gate accepts \(shape.name) now: remove its gap")
            _ = try shape.graph(shape.copies)
        case .ownProcessBesideOwnedMember, .awaitedActionOfModelWithMembers:
            Issue.record("\(shape.name) compiles: remove its gap")
        }
    }

    /// The macro refuses the member these shapes hold. Its compiler names the cause for the member with its own process;
    /// a refused awaited action fails later, in Swift's type check of the generated code, which this test cannot run,
    /// so those shapes are held by the list alone.
    @Test(arguments: refusedShapes)
    func refusedShape(_ shape: RefusedShape) throws {
        let source = try String(contentsOf: ShapeFiles.refused.appendingPathComponent(shape.name + ".swift"), encoding: .utf8)
        guard shape.gap == .ownProcessBesideOwnedMember else {
            #expect(shape.gap == .awaitedActionOfModelWithMembers, "\(shape.name) is refused for an unlisted reason")
            return
        }
        let member = try #require(source.split(separator: "struct ").map { String($0.prefix { $0 != " " }) }
            .first { $0.hasPrefix("M_") })
        #expect(throws: (any Error).self, "\(shape.name): the macro accepts \(member) now: remove its gap") {
            do { _ = try CompiledModel(source: source, declarationNamed: member) } catch {
                #expect(String(describing: error).contains("cannot yet give its own process"), "\(shape.name): \(error)")
                throw error
            }
        }
    }
}

/// Keeps Tests/Fixtures/CompositionShapes.digests the digests of TLC's full graphs. Runs when COMPOSITION_SHAPES_GRAPHS
/// names a folder of them; with COMPOSITION_SHAPES_RECORD=1 it writes the digests from that folder instead.
@Suite(.enabled(if: ShapeFiles.fullGraphs != nil))
struct CompositionShapeDigestTests {
    @Test func digestsAreTheFullGraphs() throws {
        let folder = try #require(ShapeFiles.fullGraphs)
        var found: [String: ShapeDigest] = [:]
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".graph") {
            let name = String(file.dropLast(6))
            found[name] = try ShapeDigest(graph: #require(try ShapeFiles.golden(name)))
        }
        if ProcessInfo.processInfo.environment["COMPOSITION_SHAPES_RECORD"] == "1" {
            let lines = found.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.line)" }
            try Data(([ShapeDigest.header] + lines).joined(separator: "\n").appending("\n").utf8).write(to: ShapeFiles.digestFile)
        } else {
            let differing = Set(found.keys).union(ShapeFiles.digests.keys).filter { found[$0] != ShapeFiles.digests[$0] }
            #expect(differing.isEmpty, "the folder's graphs are not the held ones: \(differing.sorted())")
        }
    }
}
