import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACompiler
import Testing

/// Why a shape does not work yet. A shape with no gap must work: its Swift checker graph is TLC's graph of its export,
/// state for state and edge for edge. A shape with a gap must still fail in the listed way, so a fix that closes a gap
/// fails this test until the gap is removed from scripts/composition-shapes.py.
enum Gap: Sendable {
    /// The system machine does not run copies that hold members of their own: it refuses to build them
    /// (`copiesNotBuilt`), or, for a member given a link, cannot resolve that link inside a copy (`unresolvedLink`).
    case copiesThatHoldMembers
    /// A holder whose process awaits a linked member's answer: `#check`'s search on the system machine throws
    /// `memberMismatch` routing the answer back, so `#check` gives no verdict, and the runs have no check graph to be
    /// confirmed against (no run evidence yet). The composer gives TLC's graph (ComposedShapeTests). Goes with the system
    /// machine, when `#check` moves to the composer.
    case awaitsAMember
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
                starts: { _ in starts })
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
            if name == "WL_OC_PNS" || name == "WL_OC_POS" {
                try checkQueuedCopy(graph, observed: { states[try #require(index[$0])] })
            }
            return ShapeGraph(states: states, starts: starts, edges: edges)
        }
    }
}

struct Unfinished: Error, CustomStringConvertible { let description: String }

enum ShapeFiles {
    static let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    static let shapes = tests.appendingPathComponent("Shapes")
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
    /// Checking a safety claim need never project the graph. Refuse before giving the search any starts.
    @Test func ownedCopiesAwaitingASuppliedLinkCannotStart() {
        let refusal = SystemMachineError.copiesNotBuilt("ms",
            "owned copies whose process awaits an answer on a link their holder gives them")
        func refused<Spec: SystemSpecification>(_ machine: SystemMachine<Spec>.Type, _ path: String)
        where Spec.Configuration == EmptyModelConfiguration {
            #expect(throws: refusal) { _ = try machine.initialMachines(copies: [path: 2]) }
        }
        refused(T_OC_PNA.Machine.self, "ms")
        refused(T_OC_POA.Machine.self, "ms")
        refused(WO_OC_PNA.Machine.self, "p.ms")
        refused(WO_OC_POA.Machine.self, "p.ms")
        refused(WL_OC_PNA.Machine.self, "p.ms")
        refused(WL_OC_POA.Machine.self, "p.ms")
    }

    @Test func anEmptyOwnedDictionaryChecksTheTypeOfFutureCopies() throws {
        let refusal = SystemMachineError.copiesNotBuilt("ms", "copies that hold members of their own")
        #expect(throws: refusal) { _ = try T_OC_NON.Machine.initialMachines(copies: ["ms": 1]) }
        // A linked child has its own runner, even when the holder supplies another link.
        #expect(throws: refusal) { _ = try T_OC_NLN.Machine.initialMachines(copies: ["ms": 1]) }
        #expect(throws: refusal) { _ = try T_OC_NLS.Machine.initialMachines(copies: ["ms": 1]) }

        let nested = SystemMachineError.copiesNotBuilt("shelves", "copies that hold members of their own")
        #expect(throws: nested) { _ = try FamilyShelfCopies.Machine.initialMachines(copies: ["shelves": 1]) }

        let starts = try DynamicFamilyDesk.Machine.initialMachines(copies: ["workers": 1])
        let empty = try #require(starts.first)
        #expect(try empty._liveState.workers.isEmpty)
    }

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
                #expect(["copiesNotBuilt", "unresolvedLink"].contains { "\(error)".contains($0) }, "\(shape.name): \(error)")
            }
        case .awaitsAMember:
            do {
                _ = try shape.graph(shape.copies)
                Issue.record("\(shape.name) now checks on #check's search: remove its gap")
            } catch {
                #expect("\(error)".contains("memberMismatch"), "\(shape.name): \(error)")
            }
        }
    }
}

/// A second request waits for the first copy's finish. Once it finishes,
/// the service queue can still withhold room, independently of priority.
private func checkQueuedCopy<Spec: SystemSpecification>(
    _ graph: ReachabilityGraph<SystemMachine<Spec>>, observed: (SystemSnapshot) throws -> [String]
) throws {
    #expect(graph.stateCount == 63)
    #expect(graph.edgeCount == 116)
    var waiting = 0
    var ready = 0
    for (state, edges) in graph.transitions {
        let machine = SystemMachine<Spec>(snapshot: state)
        let inbox = try #require(machine.wires.firstIndex { $0.carried != nil })
        guard !state.queues[inbox].pending.isEmpty else { continue }
        let fields = try observed(state)
        guard fields.contains("heard={}"), fields.filter({ $0 == "rung=TRUE" }).count == 1 else { continue }
        waiting += 1
        let request = machine.wires[inbox].delivery
        #expect(!edges.contains { $0.action == request })
        #expect(try machine.successors(for: request).isEmpty)
        #expect(try !machine.refusesAFront())
        let finishes = try edges.filter { try !observed($0.target).contains("heard={}") }
        try #require(finishes.count == 1)
        let next = finishes[0].target
        #expect(state.queues[inbox] == next.queues[inbox])
        if graph.actions(leaving: next).contains(request) { ready += 1 }
    }
    #expect(waiting == 6)
    #expect(ready == 4)
}
