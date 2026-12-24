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
    static let golden = tests.deletingLastPathComponent().appendingPathComponent("Fixtures/CompositionShapes")

    /// TLC's graph of the shape's export, without TLC's stutter at a finished state. Nil when the gate refuses it.
    static func golden(_ name: String) throws -> Set<String>? {
        let file = golden.appendingPathComponent(name + ".graph")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
    }
}

@Suite("Every composition shape works, or fails the listed way")
struct CompositionShapeTests {
    @Test(arguments: compiledShapes)
    func compiledShape(_ shape: CompiledShape) throws {
        let held = try ShapeFiles.golden(shape.name).map(ShapeGraph.init(held:))
        switch shape.gap {
        case nil:
            let expected = try #require(held, "no TLC graph for \(shape.name): the gate refuses it, so it has a gap")
            let found = try shape.graph(shape.copies)
            #expect(found.isIsomorphic(to: expected), """
                \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
                TLC \(expected.states.count) states, \(expected.edgeCount) edges
                only Swift \(Set(found.states.map { $0.joined(separator: " ") }).subtracting(expected.states.map { $0.joined(separator: " ") }).sorted().prefix(3))
                only TLC \(Set(expected.states.map { $0.joined(separator: " ") }).subtracting(found.states.map { $0.joined(separator: " ") }).sorted().prefix(3))
                """)
        case .copiesThatHoldMembers:
            do {
                _ = try shape.graph(shape.copies)
                Issue.record("\(shape.name) now builds its copies: remove its gap")
            } catch {
                #expect("\(error)".contains("copiesNotBuilt"), "\(shape.name): \(error)")
            }
        case .gateRefusesCopiesThatHoldMembers:
            #expect(held == nil, "the gate accepts \(shape.name) now: remove its gap")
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
