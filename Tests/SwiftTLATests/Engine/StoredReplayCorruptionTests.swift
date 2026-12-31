@_spi(Checking) @testable import SwiftTLA
import Testing

/// Corrupt stored evidence after the real search or request, independently of
/// malformed input handling and the public verdict projection.
struct StoredReplayCorruptionTests {
    private struct Case {
        let graph: StateGraph
        let slot: Int
        let forged: Int

        var path: [Int] { [1, graph.count] }
    }

    // Evidence: no second slot. Endpoint: same source, wrong target, in
    // both arrival orders. Origin: same target, different initial source.
    private var cases: [Case] {
        [
            Case(graph: .init(count: 2, offsets: [0, 1, 1], targets: [2], initial: [1]), slot: 1, forged: 2),
            Case(graph: .init(count: 2, offsets: [0, 2, 2], targets: [1, 2], initial: [1]), slot: 2, forged: 1),
            Case(graph: .init(count: 2, offsets: [0, 2, 2], targets: [2, 1], initial: [1]), slot: 1, forged: 2),
            Case(graph: .init(count: 3, offsets: [0, 1, 2, 2], targets: [3, 3], initial: [1, 2]), slot: 1, forged: 2)
        ]
    }

    private func writer(_ graph: StateGraph) throws -> PathSearch {
        let states = 1...graph.count
        var model = PathSearch()
        model.find(graph: graph, from: .init(members: states.map { graph.initial.contains($0) }),
                   to: .init(members: states.map { $0 == graph.count }), within: .init(members: states.map { _ in true }),
                   keeping: graph.targets.map { _ in true })
        var machine = try PathSearch._ownedProjection(model, binding: .root)
        // The first row contains the destination in each fixture. Stop on
        // the complete path, while the writer still owes its output.
        for _ in 0...graph.initial.count { try machine.step(.start) }
        try machine.step(.take)
        for _ in 0..<graph.offsets[1] where machine.found == 0 { try machine.step(.scan) }
        try machine.step(.take)
        try #require(machine.phase == .writing && machine.walker == graph.count)
        return machine
    }

    private func reject(_ forged: PathSearch) throws {
        let failures = try forged.violatedInvariants(checking: [.pathFollowsMoves], atLevel: 1)
        #expect(failures == [.pathFollowsMoves])
    }

    @Test func reconstructedMovesMustMatchTheGraphAndFilters() throws {
        for item in cases {
            var machine = try writer(item.graph)
            try machine.step(.write)
            try #require(machine.path == [item.graph.count] && machine.walker == 1)
            #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            var forgedSlots = machine.via
            forgedSlots[item.graph.count - 1] = item.forged
            try reject(machine.replacing(via: forgedSlots))

            try machine.step(.write)
            try #require(machine.path == item.path && machine.walker == 0)
            try #require(machine.via[item.graph.count - 1] == item.slot)
            #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            try reject(machine.replacing(via: forgedSlots))
            var keeping = machine.keeping
            keeping[item.slot - 1] = false
            try reject(machine.replacing(keeping: keeping))
            var within = machine.within
            within[item.graph.count - 1] = false
            try reject(machine.replacing(within: within))
            try reject(machine.replacing(path: [1] + machine.path))
        }
    }

    // Replay knows its local shape. Only the owner has the graph. Use the
    // generated initializer to replace this one private(set) child in a copy.
    private func replacingReplay(in original: Checker, with mutated: Replay) -> Checker {
        Checker(
            budget: original.budget, goals: original.goals, invariants: original.invariants,
            usesView: original.usesView, frozenFields: original.frozenFields,
            shorterStops: original.shorterStops, stopOnViolation: original.stopOnViolation,
            stopOnReachability: original.stopOnReachability, retainGraph: original.retainGraph,
            temporalClaims: original.temporalClaims, explore: original.explore, paths: original.paths,
            replay: mutated, judge: original.judge, claim: original.claim, acceptsFinite: original.acceptsFinite,
            decisiveMoves: original.decisiveMoves, boundaries: original.boundaries,
            earlierFairFailure: original.earlierFairFailure, visits: original.visits,
            projected: original.projected, graph: original.graph,
            tracing: original.tracing, leadTrace: original.leadTrace,
            temporalStatus: original.temporalStatus, temporalTrace: original.temporalTrace)
    }

    /// Drive the real owner to the claim, so its completion status follows the explored rows.
    private func waiting(for graph: StateGraph) throws -> Checker {
        var owner = Checker(budget: graph.count, goals: 1, invariants: 1, usesView: false, frozenFields: 0,
                            shorterStops: false, stopOnViolation: false, stopOnReachability: false,
                            retainGraph: true, temporalClaims: 1)
        let arrive = Checker.StepInput.arrive(changed: .init(members: []), containsGoal: .init(members: []), permitted: true)
        func send(_ input: Checker.StepInput) throws {
            owner._said.removeAll()
            _ = try owner._performStep(input, choices: nil, assertions: nil)
        }
        try send(.start)
        for _ in graph.initial {
            try send(arrive)
            try send(.constraint(holds: true))
            try send(.observedGoals(found: .init(members: [false])))
            try send(.safety(broken: .init(members: [false])))
            try send(.identity(seen: 0, moved: false))
        }
        try send(.initialsDone)
        var known = graph.initial.count
        for source in 1...graph.count {
            try #require(owner._said == [.expand(state: .init(number: source))])
            for slot in graph.offsets[source - 1]..<graph.offsets[source] {
                let target = graph.targets[slot]
                try send(arrive)
                if target <= known {
                    try send(.identity(seen: target, moved: false))
                    try #require(owner._said == [.retained(state: .init(number: target))])
                } else {
                    try send(.identity(seen: 0, moved: false))
                    try send(.constraint(holds: true))
                    try send(.observedGoals(found: .init(members: [false])))
                    try send(.safety(broken: .init(members: [false])))
                    try #require(owner._said == [.admitted(state: .init(number: target))])
                    known += 1
                }
            }
            try send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        }
        try #require(owner._said == [.topology])
        try send(.sealed(graph: graph, projected: []))
        try #require(owner._said.last == .temporalClaim(number: .init(number: 1)))
        owner._said.removeAll()
        return owner
    }

    @Test(arguments: [0, 2])
    func aTemporalWitnessMustStartAtAnInitialState(_ loop: Int) throws {
        let graph = StateGraph(count: 2, offsets: [0, 1, 2], targets: [2, 2], initial: [1])
        var owner = try waiting(for: graph)
        let wrong = Trace(path: [2], loop: [2], edges: [loop])
        #expect(throws: Refusal.self) { try owner.judged(status: .violated, trace: wrong) }
        #expect(owner.claim == 1 && !owner.replay.replaying && owner._said.isEmpty)
        let right = Trace(path: [1, 2], loop: [2], edges: [1, loop])
        try owner.judged(status: .violated, trace: right)
        #expect(owner._said == [.confirm(from: .init(number: 1), to: .init(number: 2), edge: 1)])
    }

    private func pending(_ item: Case) throws -> Checker {
        let graph = item.graph
        var owner = try waiting(for: graph)
        let trace = Trace(path: item.path, loop: [graph.count], edges: [item.slot, 0])
        try owner.judged(status: .violated, trace: trace)
        let expected = Checker.Output.confirm(from: .init(number: 1), to: .init(number: graph.count), edge: item.slot)
        try #require(owner._said == [expected])
        try #require(owner.claim == -1 && owner.replay.replaying && owner.replay.step == 0)
        return owner
    }

    @Test func aPendingConfirmationMustStillNameItsStoredMove() throws {
        for item in cases {
            let owner = try pending(item)
            #expect(owner.replay.asksOnlyMoves)
            #expect(owner.confirmationMatchesGraph)
            let state = owner.replay
            let trace = state.trace
            var slots = trace.edges
            slots[state.step] = item.forged
            let forged = try state.replacing(trace: Trace(path: trace.path, loop: trace.loop, edges: slots))
            let corrupted = replacingReplay(in: owner, with: forged)
            // The very same positive, well-shaped ordinal passes the old local
            // claim. The compositional invariant must kill this mutation.
            #expect(corrupted.replay.asksOnlyMoves)
            #expect(!corrupted.confirmationMatchesGraph)
        }
    }

    @Test func aQuestionMustUseTheAdjacentPairInTheSuppliedTrace() throws {
        let item = try #require(cases.first)
        let owner = try pending(item)
        let state = owner.replay
        let trace = state.trace
        try #require(trace == Trace(path: [1, 2], loop: [2], edges: [1, 0]))
        // Change just the last prefix state. The requested head no longer names slot 1,
        // and the loop does not close on the end of the prefix.
        let disconnected = try state.replacing(trace: Trace(path: [1, 1], loop: trace.loop, edges: trace.edges))
        #expect(!disconnected.asksOnlyMoves)
        #expect(!replacingReplay(in: owner, with: disconnected).confirmationMatchesGraph)
        let forged = try state.replacing(trace: Trace(path: [1, 1], loop: [1], edges: trace.edges))
        #expect(forged.asksOnlyMoves)
        #expect(!replacingReplay(in: owner, with: forged).confirmationMatchesGraph)
        let stutter = try state.replacing(step: 1)
        #expect(!stutter.asksOnlyMoves)
    }
}

private extension PathSearch {
    func replacing(within withinValue: [Bool]? = nil, keeping keepingValue: [Bool]? = nil,
        via viaValue: [Int]? = nil, path pathValue: [Int]? = nil) throws -> Self {
        let altered = Self(phase: phase, graph: graph, from: from, collecting: collecting, to: to,
            within: withinValue ?? within, keeping: keepingValue ?? keeping, parent: parent,
            via: viaValue ?? via, queue: queue, ends: ends, started: started, head: head, current: current,
            edge: edge, found: found, walker: walker, path: pathValue ?? path)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried)
    }
}

private extension Replay {
    func replacing(trace traceValue: Trace? = nil, step stepValue: Int? = nil) throws -> Self {
        let altered = Self(trace: traceValue ?? trace, count: count, step: stepValue ?? step, replaying: replaying)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried)
    }
}
