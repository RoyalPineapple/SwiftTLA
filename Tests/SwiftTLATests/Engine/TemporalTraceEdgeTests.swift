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
    private typealias Machine = RankedTemporalMoves.Machine

    private func search(_ inputs: [Machine.Action]) throws -> ComposedCheck<LinkedGraphObservation> {
        let composition = try #require(LinkedComposition(composing: RankedTemporalMoves(), inputs: inputs))
        return try ComposedCheck(LinkedGraphObservation(composition: composition), budget: 4)
    }

    /// Keep the production rows, including their input order and parallel slots.
    /// The public request below checks the generated model's unrestricted domain.
    private func violation(_ run: ComposedCheck<LinkedGraphObservation>) throws -> Trace {
        let states = try run.stored.map { state in
            let root = try #require(state.values.first?.base as? LinkedKeyed<RankedTemporalMoves>)
            return root.value
        }
        let labels = run.moves
        let promised = RankedTemporalMoves._linkedName(RankedTemporalMoves._linkedInput(.promised))
        let condition = try #require(RankedTemporalMoves._linkedFairness?.first)
        let scope = condition.name
        #expect(condition.strong)
        #expect(condition.covers?(.input(.promised)) == true)
        #expect(condition.covers?(.input(.ordinary)) == false)
        let graph = run.exploredGraph
        let checker = TemporalGraphAdapter<Int, Int, Int>(
            graph: graph, actions: labels.indices.map { $0 + 1 }, redirects: [],
            fairness: [(1, condition.strong)], matches: { slot, _ in labels[slot - 1] == promised },
            changes: { from, to, _ in from != to },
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

    @Test("Trace lookup refuses invalid positions before indexing the graph")
    func malformedTrace() throws {
        let run = try search([.ordinary, .promised, .reset])
        #expect(throws: ComposedRefusal.self) { _ = try run.steps(Trace(path: [2], loop: [2], edges: [0])) }
        #expect(throws: ComposedRefusal.self) { _ = try run.steps(Trace(path: [2], loop: [1, 2], edges: [3, 1])) }
        #expect(throws: ComposedRefusal.self) { _ = try run.steps(Trace(path: [0, 1], loop: [], edges: [1])) }
        #expect(throws: ComposedRefusal.self) { _ = try run.steps(Trace(path: [1, 3], loop: [], edges: [1])) }
        // The third slot exists, but it belongs to the reverse row.
        for slot in [Int.min, -1, 3, 4, Int.max] {
            #expect(throws: ComposedRefusal.self) { _ = try run.steps(Trace(path: [1, 2], loop: [], edges: [slot])) }
        }
        // Slot one belongs to state one but reaches state two.
        #expect(throws: ComposedRefusal.self) { _ = try run.steps(Trace(path: [1], loop: [1], edges: [1])) }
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
        let state = StateID(number: 1)
        #expect(replay._swiftTLAOutputs._said == [.confirm(from: state, to: state, edge: 2)])
        replay._swiftTLAOutputs._said = []
        try replay.stepped(taken: true)
        #expect(replay._swiftTLAOutputs._said == [.confirmed(trace: trace)])
    }

    @Test("The linked run and replay both name the fair action among parallel edges")
    func parallelFairMove() throws {
        let run = try search([.ordinary, .promised, .reset])
        let trace = try violation(run)
        #expect(trace == Trace(path: [1], loop: [2, 1], edges: [2, 3]))
        let steps = try run.steps(trace)
        #expect(steps.compactMap(\.move) == ["promised", "reset"])

        var replay = Replay()
        replay.replay(trace: trace)
        let one = StateID(number: 1), two = StateID(number: 2)
        #expect(replay._swiftTLAOutputs._said == [.confirm(from: one, to: two, edge: 2)])
        replay._swiftTLAOutputs._said = []
        try replay.stepped(taken: true)
        #expect(replay._swiftTLAOutputs._said == [.confirm(from: two, to: one, edge: 3)])
        replay._swiftTLAOutputs._said = []
        try replay.stepped(taken: true)
        #expect(replay._swiftTLAOutputs._said == [.confirmed(trace: trace)])
    }

    @Test("The retained graph names an explicit self-loop, ranking the actions before implicit stutter")
    func namedLoop() throws {
        let run = try search([.zulu, .alpha])
        let trace = try violation(run)
        #expect(trace == Trace(path: [1], loop: [1], edges: [2]))
        let steps = try run.steps(trace)
        #expect(steps.last?.move == "alpha")
        var replay = Replay()
        replay.replay(trace: trace)
        let state = StateID(number: 1)
        #expect(replay._swiftTLAOutputs._said == [.confirm(from: state, to: state, edge: 2)])
    }

    @Test("An implicit stutter on an empty row needs no authored action")
    func implicitStutter() throws {
        let run = try search([])
        let trace = try violation(run)
        #expect(trace == Trace(path: [1], loop: [1], edges: [0]))
        let steps = try run.steps(trace)
        #expect(steps.count == 2)
        #expect(steps.last?.move == nil)
        var replay = Replay()
        replay.replay(trace: trace)
        #expect(replay._swiftTLAOutputs._said == [.confirmed(trace: trace)])
    }
}
