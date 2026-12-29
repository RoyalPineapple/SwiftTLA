import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACompiler
import Testing

/// Why a shape does not work yet. A shape with no gap must work: its Swift checker graph is TLC's graph of its export,
/// state for state and edge for edge. A shape with a gap must still fail in the listed way, so a fix that closes a gap
/// fails this test until the gap is removed from scripts/composition-shapes.py.
enum Gap: Sendable {
    /// The owner cannot yet route a return to a suspended process in one of its owned copies.
    case awaitingOwnedCopy
}

struct CompiledShape: Sendable, CustomTestStringConvertible {
    let name: String
    /// The bound of the shape's copies, by their path from the top model, as `#check(copies:)` names them.
    let copies: [String: Int]?
    let gap: Gap?
    /// The Swift checker's graph, explored by `#check`'s own search with every copy bound to `copies`.
    let graph: @Sendable ([String: Int]?) throws -> ShapeGraph
    let check: @Sendable (Set<String>) throws -> Void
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
        @Sendable func explore(_ copies: [String: Int]?, completion: Bool = false) throws -> (starts: [SystemMachine<Spec>], graph: ReachabilityGraph<SystemMachine<Spec>>) {
            typealias M = SystemMachine<Spec>
            let starts = try M.initialMachines(copies: copies ?? [:])
            let report = try CheckRequest<M>(name, checking: completion ? Set(M.Property.allCases) : [],
                deadlock: completion ? .satisfied : nil,
                starts: { _ in starts })
                .checkReport(maximumStates: 100_000)
            if completion {
                try AuthorModelShape.verifyCompletion(report, name: name)
            }
            guard case .exhausted(let graph) = report.outcome else { throw Unfinished(description: "\(report)") }
            return (starts, graph)
        }
        confirmRuns = { seeds, runtime in
            let (starts, graph) = try explore(copies)
            return try await RunsStayInCheck.confirm(CheckedGraph(graph), starts: starts, seeds: seeds, runtime: runtime,
                                                      requireTerminal: name.hasPrefix("AW_"))
        }
        graph = { copies in
            let graph = try explore(copies, completion: name.hasPrefix("AW_")).graph
            return try ShapeGraph(checking: graph)
        }
        check = { held in
            let report = try explore(copies, completion: name.hasPrefix("AW_")).graph
            try compareCheckedGraph(report, held: held, name: name)
        }
    }
}

private func compareCheckedGraph<Spec: SystemSpecification>(
    _ report: ReachabilityGraph<SystemMachine<Spec>>, held: Set<String>, name: String
) throws {
    let found = try ShapeGraph(checking: report)
    let expected = try ShapeGraph(held: held)
    #expect(found.isIsomorphic(to: expected), """
        \(name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
        TLC \(expected.states.count) states, \(expected.edgeCount) edges
        """)
    if name == "WL_OC_PNS" || name == "WL_OC_POS" {
        try checkQueuedCopy(report, observed: { ShapeGraph.observe(swift: try report.formalProjection(of: $0)) })
    }
    let labelled = try StrictShapeGraph(report)
    let oracle = try StrictShapeGraph(held: held, detail: .contents)
    if let mismatch = labelled.mismatch(with: oracle) { Issue.record("\(name) \(mismatch)") }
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
        refused(T_OC_PNA.Interleaving.self, "ms")
        refused(T_OC_POA.Interleaving.self, "ms")
        refused(T_OC_PLA.Interleaving.self, "ms")
        refused(WO_OC_PNA.Interleaving.self, "p.ms")
        refused(WO_OC_POA.Interleaving.self, "p.ms")
        refused(WO_OC_PLA.Interleaving.self, "p.ms")
        refused(WL_OC_PNA.Interleaving.self, "p.ms")
        refused(WL_OC_POA.Interleaving.self, "p.ms")
        refused(WL_OC_PLA.Interleaving.self, "p.ms")
    }

    @Test func processFamilyInsideAnInsertedCopyHasSeparateTurnSites() throws {
        let start = try #require(try FamilyShelfCopies.Interleaving.initialMachines(copies: ["shelves": 1]).first)
        let id = MemberID<OwnedFamilyShelf>(number: 1)
        let inserted = try #require(try start.successors(for: .add(id: id)).first)
        let steps = try inserted.successors()
        #expect(steps.map(\.action) == [
            ._inside_shelves(id, ._inside_family(.record(process: false))),
            ._inside_shelves(id, ._inside_family(.record(process: true))),
        ])
        let orders = try steps.map { try $0.machine._liveState.shelves[id]?.family.order }
        #expect(orders == [[false], [true]])
    }

    @Test func aSupportedEmptyPopulationStartsEmpty() throws {
        let starts = try DynamicFamilyDesk.Interleaving.initialMachines(copies: ["workers": 1])
        let empty = try #require(starts.first)
        #expect(try empty._liveState.workers.isEmpty)
    }

    @Test func reopeningACopyRetiresBothQueues() async throws {
        let file = ShapeFiles.tests.deletingLastPathComponent().appendingPathComponent("Fixtures/LinkedCopies/T_LC_Reopen.graph")
        let held = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        typealias M = T_LC_Reopen.Interleaving
        let start = try #require(try M.initialMachines(copies: ["ms": 2]).first)
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 1_000,
            checking: ModelChecks(properties: Set(M.Property.allCases), checkDeadlock: false))
        #expect(graph.safetyViolations.isEmpty)
        try compareCheckedGraph(graph, held: Set(held), name: "T_LC_Reopen")
        let oracle = CheckedGraph(graph)
        let ids = MemberID<M_NNN>.pool(2)
        for id in ids {
            let log = StepLog<M>()
            let actor = try await MachineActor(machine: start, observing: { log.append($0) }, handler: nil)
            for key in ids { try await actor.send(.add(id: key)) }
            try await actor.send(.reopen(id: id))
            try await actor.settle()
            let committed = log.all
            #expect(oracle.refuses(committed, from: start.snapshot, requireTerminal: true) == nil)
            let final = try await actor.model
            #expect(final.heard == Set(ids) && final.reopened)
        }
    }

    @Test(arguments: compiledShapes.filter { $0.name.hasPrefix("AW_") })
    func awaitedReply(_ shape: CompiledShape) throws {
        try compare(shape)
    }

    @Test(arguments: compiledShapes.filter { !$0.name.hasPrefix("AW_") })
    func compiledShape(_ shape: CompiledShape) throws {
        try compare(shape)
    }

    private func compare(_ shape: CompiledShape) throws {
        let held = try ShapeFiles.golden(shape.name)
        switch shape.gap {
        case nil:
            let expected = try #require(held, "no TLC graph for \(shape.name): the gate refuses it, so it has a gap")
            try shape.check(expected)
        case .awaitingOwnedCopy:
            let refusal = SystemMachineError.copiesNotBuilt("ms",
                "owned copies whose process awaits an answer on a link their holder gives them")
            #expect(throws: refusal) { _ = try shape.graph(shape.copies) }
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
        let unaccepted = try #require(Spec.unacceptedMessage)
        #expect(try machine.violatedInvariants(checking: [unaccepted], atLevel: 0).isEmpty)
        let finishes = try edges.filter { try !observed($0.target).contains("heard={}") }
        try #require(finishes.count == 1)
        let next = finishes[0].target
        #expect(state.queues[inbox] == next.queues[inbox])
        // The nested service inbox still has no room in two cases. That
        // prevents delivery without turning the queued request into refusal.
        let settled = SystemMachine<Spec>(snapshot: next)
        #expect(try settled.violatedInvariants(checking: [unaccepted], atLevel: 0).isEmpty)
        if graph.actions(leaving: next).contains(request) { ready += 1 }
    }
    #expect(waiting == 6)
    #expect(ready == 4)
}
