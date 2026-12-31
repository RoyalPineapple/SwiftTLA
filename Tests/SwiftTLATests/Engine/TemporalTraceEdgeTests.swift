@_spi(Checking) @testable import SwiftTLA
import SwiftTLAMacros
import Testing

/// The two named forward moves have the same endpoints. Only one fulfills the promise.
/// The two explicit self-loops are declared in the reverse of their witness order.
@TLAModel
struct RankedTemporalMoves {
    private(set) var count = 0

    @Action mutating func ordinary() throws {
        try #when(count == 0)
        count = 1
    }

    @Fair(.strong) @Action mutating func promised() throws {
        try #when(count == 0)
        count = 1
    }

    @Action mutating func reset() throws {
        try #when(count == 1)
        count = 0
    }

    @Action mutating func zulu() throws {
        try #when(count == 0)
        count = 0
    }

    @Action mutating func alpha() throws {
        try #when(count == 0)
        count = 0
    }

    @Eventually var reachesTwo: Bool { count == 2 }
    @Eventually var reachesOne: Bool { count == 1 }
}

struct TemporalTraceEdgeTests {
    private typealias Machine = RankedTemporalMoves

    private typealias Row = (from: Int, step: String, to: Int)
    private typealias Selection = (states: [Machine], edges: [Row])

    /// Project the selected action domain from the production graph without re-executing the model.
    private func search(_ inputs: [Machine.Action]) throws -> Selection {
        let root = try Machine(configuredWith: .init())
        let rows = try ReachabilityGraph(initialMachines: [root], maximumStates: 4,
                                         checking: .init(properties: [], checkDeadlock: false)).transitions
        try #require(rows.count == 2)
        let states = rows.keys.filter { $0.count == 0 || inputs.contains(.ordinary) }.sorted { $0.count < $1.count }
        var edges: [Row] = []
        for (index, state) in states.enumerated() {
            let row = try #require(rows[state])
            for transition in row where inputs.contains(transition.action) {
                let target = try #require(states.firstIndex(of: transition.target))
                edges.append((index, try Machine._systemFormalCall(for: transition.action).name, target))
            }
        }
        return (states, edges)
    }

    private func violation(_ run: Selection) throws -> Trace {
        let states = run.states
        let labels = run.edges.map(\.step)
        let promised = try Machine._systemFormalCall(for: .promised).name
        let condition = try #require(Machine(configuredWith: .init()).fairnessConditions().first)
        let scope = condition.name
        #expect(condition.isStrong)
        #expect(condition.matches(.promised))
        #expect(!condition.matches(.ordinary))
        var offsets = [0]
        for source in run.states.indices {
            offsets.append(offsets[source] + run.edges.filter { $0.from == source }.count)
        }
        let graph = StateGraph(count: states.count, offsets: offsets, targets: run.edges.map { $0.to + 1 },
                               initial: [1])
        let checker = TemporalGraphAdapter<Int, Int, Int>(
            graph: graph, actions: labels.indices.map { $0 + 1 }, redirects: [],
            fairness: [(1, condition.isStrong)],
            takes: { slot, source, _ in labels[slot] == promised && source != graph.targets[slot] - 1 },
            actionOrder: { labels[$0 - 1] < labels[$1 - 1] })
        let starts = graph.initial.map { $0 - 1 }
        let reached = states.map(\.reachesOne)
        let missed = states.map(\.reachesTwo)
        let first = try checker.evaluate(.eventually { state, _ in reached[state] },
                                         initialStates: starts, renderScope: { _ in scope })
        let second = try checker.evaluate(.eventually { state, _ in missed[state] },
                                          initialStates: starts, renderScope: { _ in scope })
        #expect(first.report.status == (reached.contains(true) ? .satisfied : .violated))
        #expect(second.report.status == .violated)
        return second.trace
    }

    @Test("The checker rejects non-roots and malformed physical slots before replay")
    func malformedTrace() throws {
        let graph = StateGraph(count: 2, offsets: [0, 2, 3], targets: [2, 2, 1], initial: [1])
        var columns = CheckedColumns<Int, String>()
        columns.states = [0, 1]
        columns.moves = ["ordinary", "promised", "reset"]
        try columns.verify(graph)
        for slot in [Int.min, -1, 0, 3, 4, Int.max] {
            #expect(throws: GraphEvidenceError.invalidTopology) {
                _ = try columns.receipt(slot, from: 1, to: 2, in: graph)
            }
        }
        for (from, to) in [(0, 1), (1, 3), (1, 1)] {
            #expect(throws: GraphEvidenceError.invalidTopology) {
                _ = try columns.receipt(1, from: from, to: to, in: graph)
            }
        }
        #expect(try columns.receipt(1, from: 1, to: 2, in: graph).move == "ordinary")
        #expect(try columns.receipt(2, from: 1, to: 2, in: graph).move == "promised")
    }

    @Test("A visit behind its retained position cannot occupy a physical slot")
    func malformedVisit() throws {
        var columns = CheckedColumns<Int, String>()
        #expect(throws: GraphEvidenceError.inconsistentArrival) {
            _ = try columns.append("rejected", actual: 1, redirected: false, visit: 0, keptInRow: 1)
        }
        let slot = try columns.append("accepted", actual: 1, redirected: false, visit: 2, keptInRow: 1)
        #expect(slot == 1)
        #expect(columns.moves == ["accepted"])
        #expect(columns.visits == [0: 2])
    }

    @Test("An all-roots observation must cover every state in the graph")
    func incompleteObservation() throws {
        let checker = TemporalGraphAdapter<Int, Int, Int>(states: [1], transitions: [1: []],
            fairness: [], matches: { $0 == $1 }, changes: { _, _, _ in true },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        #expect(throws: GraphEvidenceError.incompleteObservation) {
            _ = try checker.evaluateEverywhere(.init(kind: .eventually, children: 0, states: [], moves: [], trigger: []))
        }
        let result = try checker.evaluateEverywhere(.init(kind: .eventually, children: 0, states: [true], moves: [], trigger: []))
        #expect(result.status == .satisfied)
    }

    @Test("A violated temporal claim must supply a behavior for replay")
    func missingBehavior() throws {
        var engine = CheckerRun(configuration: .init(
            budget: 3, goals: 1, invariants: 1, usesView: false, frozenFields: 0, shorterStops: false,
            stopOnViolation: false, stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let empty = FieldSet(members: [])
        for reply in [Checker.StepInput.start, .arrive(changed: empty, containsGoal: empty, permitted: true),
                      .constraint(holds: true), .observedGoals(found: .init(members: [false])),
                      .safety(broken: .init(members: [false])), .identity(seen: 0, moved: false), .initialsDone] {
            _ = try engine.send(reply)
        }
        let request = try engine.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(request == [.topology])
        let questions = try engine.send(.sealed(graph: StateGraph(count: 1, offsets: [0, 0], targets: [], initial: [1]), projected: []))
        #expect(questions.last == .temporalClaim(number: ClaimID(number: 1)))
        for invalid in [Trace(path: [2], loop: [2], edges: [0]), Trace(path: [2], loop: [1, 2], edges: [3, 1])] {
            #expect(throws: ComposedRefusal.self) { _ = try engine.send(.judged(status: .violated, trace: invalid)) }
        }
        let absent = Trace(path: [], loop: [], edges: [])
        #expect(throws: ComposedRefusal.self) { _ = try engine.send(.judged(status: .violated, trace: absent)) }
        let prefix = Trace(path: [1], loop: [], edges: [])
        #expect(throws: ComposedRefusal.self) { _ = try engine.send(.judged(status: .violated, trace: prefix)) }
        let verdict = try engine.send(.judged(status: .satisfied, trace: absent))
        #expect(verdict.first == .temporalVerdict(claim: ClaimID(number: 1), status: .satisfied, trace: absent))
    }

    @Test("The ordinary check keeps the fair action among parallel edges")
    func publicWitness() throws {
        let request = CheckRequest<Machine>("RankedTemporalMoves", checking: Set(Machine.Property.allCases), deadlock: nil)
        let report = try request.checkReport(maximumStates: 4)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("Expected a complete graph"); return }
        let trace = try #require(graph.temporalResults[.reachesTwo]?.witness)
        #expect(trace.prefixActions.isEmpty)
        #expect(trace.cycleActions == [.promised, .reset])
        #expect(graph.temporalResults[.reachesOne]?.status == .satisfied)
    }

    @Test("A promise enabled on alternate turns binds only under strong fairness", arguments: [false, true])
    func intermittentPromise(strong: Bool) throws {
        let checker = TemporalGraphAdapter<Int, Int, Int>(states: [1, 2], transitions: [
            1: [.init(source: 1, action: 1, target: 2), .init(source: 1, action: 2, target: 2)],
            2: [.init(source: 2, action: 3, target: 1)]
        ], fairness: [(2, strong)], matches: { $0 == $1 },
           actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let result = try checker.analyze(.eventually { _, _ in false }, initialStates: [1], renderScope: String.init)
        let witness = try #require(result.witness)
        #expect(witness.cycleActions == [strong ? 2 : 1, 3])
    }

    @Test("A promise on an explicit parallel self-loop stays attached to its exact slot")
    func parallelFairSelfLoop() throws {
        let checker = TemporalGraphAdapter<Int, Int, Int>(states: [1], transitions: [
            1: [.init(source: 1, action: 1, target: 1), .init(source: 1, action: 2, target: 1)]
        ], fairness: [(2, false)], matches: { $0 == $1 }, changes: { _, _, _ in true },
           actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let result = try checker.analyze(.eventually { _, _ in false }, initialStates: [1], renderScope: String.init)
        let witness = try #require(result.witness)
        #expect(witness.cycleActions == [2])
        let trace = Trace(path: witness.prefix, loop: Array(witness.cycle.dropFirst()),
                          edges: witness.cycleActions.map { $0 ?? 0 })
        var replay = Replay()
        replay.replay(trace: trace)
        try #require(replay._swiftTLAOutputs._said == [.confirm(at: 1)])
        #expect(replay.trace.edges[replay.step] == 2)
        replay._swiftTLAOutputs._said = []
        try replay.stepped(taken: true)
        #expect(replay._swiftTLAOutputs._said == [.confirmed])
    }

    @Test("The linked run and replay both name the fair action among parallel edges")
    func parallelFairMove() throws {
        let run = try search([.ordinary, .promised, .reset])
        let trace = try violation(run)
        try #require(trace == Trace(path: [1], loop: [2, 1], edges: [2, 3]))
        #expect(run.edges.map(\.step) == ["ordinary", "promised", "reset"])
        #expect(trace.edges.map { run.edges[$0 - 1].step } == ["promised", "reset"])

        var replay = Replay()
        replay.replay(trace: trace)
        try #require(replay._swiftTLAOutputs._said == [.confirm(at: 1)])
        #expect(replay.trace.edges[replay.step] == 2)
        replay._swiftTLAOutputs._said = []
        try replay.stepped(taken: true)
        try #require(replay._swiftTLAOutputs._said == [.confirm(at: 2)])
        #expect(replay.trace.edges[replay.step] == 3)
        replay._swiftTLAOutputs._said = []
        try replay.stepped(taken: true)
        #expect(replay._swiftTLAOutputs._said == [.confirmed])
    }

    @Test("The retained graph names an explicit self-loop, ranking the actions before implicit stutter")
    func namedLoop() throws {
        let run = try search([.zulu, .alpha])
        let trace = try violation(run)
        #expect(trace == Trace(path: [1], loop: [1], edges: [2]))
        #expect(run.edges.map(\.step) == ["zulu", "alpha"])
        var replay = Replay()
        replay.replay(trace: trace)
        try #require(replay._swiftTLAOutputs._said == [.confirm(at: 1)])
        #expect(replay.trace.edges[replay.step] == 2)
    }

    @Test("An implicit stutter on an empty row needs no authored action")
    func implicitStutter() throws {
        let run = try search([])
        let trace = try violation(run)
        #expect(trace == Trace(path: [1], loop: [1], edges: [0]))
        #expect(run.edges.isEmpty)
        var replay = Replay()
        replay.replay(trace: trace)
        #expect(replay._swiftTLAOutputs._said == [.confirmed])
    }
}
