import SwiftTLA
import SwiftTLAMacros

/// ClaimSequence: two named moves at state 1 both return to 1. With no fairness obligations,
/// repeating either move forever violates "eventually 2" and "eventually 3". Supply one valid
/// lasso per claim to expose the physical ordinal. This exercises replay, not the judge's tie break.
/// With no moves, stutter breaks the first claim and the second ("eventually 1") holds.
@TLAModel
struct ClaimOrderSelfCheck {
    let parallelMoves: Bool
    /// Leave the first reply due from the author unanswered: a judgment or its confirmation.
    let withholdFirst: Bool
    @Owned private(set) var checker: Checker
    private(set) var turn = 0
    private(set) var publications = 0
    private(set) var unexpected = false
    private(set) var slots: [Int] = []

    var offered: StateGraph {
        StateGraph(count: 1, offsets: [0, slots.count], targets: slots, initial: [1])
    }

    init(parallelMoves: Bool, withholdFirst: Bool) {
        self.parallelMoves = parallelMoves
        self.withholdFirst = withholdFirst
        checker = Checker(budget: 3, goals: 1, invariants: 1, usesView: false, frozenFields: 0,
                          shorterStops: false, stopOnViolation: false, stopOnReachability: false,
                          retainGraph: true, temporalClaims: 2)
    }

    var firstWitness: Trace { Trace(path: [1], loop: [1], edges: [parallelMoves ? 1 : 0]) }
    var secondWitness: Trace { Trace(path: [1], loop: [1], edges: [2]) }
    var emptyTrace: Trace { Trace(path: [], loop: [], edges: []) }

    /// The caller follows a fixed script independent of which claim the checker requests.
    @Fair @Action mutating func advance() throws {
        try #when(turn < (parallelMoves ? 17 : 11) && !(withholdFirst && turn == (parallelMoves ? 14 : 9)))
        if turn == 0 {
            try checker.start()
        } else if turn == 1 {
            try checker.arrive(changed: FieldSet(members: []), containsGoal: FieldSet(members: []), permitted: true)
        } else if turn == 2 {
            try checker.constraint(holds: true)
        } else if turn == 3 {
            try checker.observedGoals(found: GoalSet(members: [false]))
        } else if turn == 4 {
            try checker.safety(broken: InvariantSet(members: [false]))
        } else if turn == 5 {
            try checker.identity(seen: 0, moved: false)
        } else if turn == 6 {
            try checker.initialsDone()
        } else if parallelMoves && (turn == 7 || turn == 9) {
            try checker.arrive(changed: FieldSet(members: []), containsGoal: FieldSet(members: []), permitted: true)
        } else if parallelMoves && (turn == 8 || turn == 10) {
            try checker.identity(seen: 1, moved: false)
        } else if turn == (parallelMoves ? 11 : 7) {
            try checker.expanded(stoppedWithMoves: false, stoppedWithout: false)
        } else if turn == (parallelMoves ? 12 : 8) {
            try checker.sealed(graph: offered, projected: [])
        } else if turn == (parallelMoves ? 13 : 9) {
            try checker.judged(status: .violated, trace: firstWitness)
        } else if !parallelMoves {
            try checker.judged(status: .satisfied, trace: emptyTrace)
        } else if turn == 15 {
            try checker.judged(status: .violated, trace: secondWitness)
        } else {
            try checker.stepped(taken: true)
        }
        turn += 1
    }

    /// Check the payload before projecting it. Later good outputs cannot hide an earlier mistake.
    @Outputs(of: \Self.checker)
    private mutating func observe(_ output: Checker.Output) {
        switch output {
        case .initialStates: record(publications == 0)
        case .checkConstraint: record(publications == 1)
        case .reachability: record(publications == 2)
        case .invariants: record(publications == 3)
        case .lookUpIdentity: record(publications == 4 || (parallelMoves && (publications == 7 || publications == 9)))
        case .retained(let state):
            record(parallelMoves && state.number == 1 && (publications == 8 || publications == 10))
            slots.append(state.number)
        case .admitted(let state): record(publications == 5 && state.number == 1)
        case .expand(let state): record(publications == 6 && state.number == 1)
        case .topology:
            record(publications == (parallelMoves ? 11 : 7) && slots == (parallelMoves ? [1, 1] : []))
        case .findings(let found):
            record(publications == (parallelMoves ? 12 : 8) && found.sources.isEmpty && found.firstBreaks == [0]
                   && found.stop == 0 && found.lead == 0 && found.leadStop == 0)
        case .fairness(let graph):
            record(graph.count == 1 && graph.initial == [1]
                   && ((parallelMoves && publications == 13 && graph.offsets == [0, 2] && graph.targets == [1, 1])
                       || (!parallelMoves && publications == 9 && graph.offsets == [0, 0] && graph.targets.isEmpty)))
        case .temporalClaim(let number):
            record((publications == (parallelMoves ? 14 : 10) && number.number == 1)
                   || (publications == (parallelMoves ? 17 : 12) && number.number == 2))
        case .confirm(let from, let to, let edge):
            record(parallelMoves && from.number == 1 && to.number == 1
                   && ((publications == 15 && edge == 1) || (publications == 18 && edge == 2)))
        case .temporalVerdict(let claim, let status, let trace):
            record((publications == (parallelMoves ? 16 : 11) && claim.number == 1 && status == .violated && trace == firstWitness)
                   || (!parallelMoves && publications == 13 && claim.number == 2 && status == .satisfied && trace == emptyTrace)
                   || (parallelMoves && publications == 19 && claim.number == 2 && status == .violated && trace == secondWitness))
        case .verdict(let verdict, let goals):
            switch verdict {
            case .broken(let trace):
                record(publications == (parallelMoves ? 20 : 14) && trace == firstWitness
                       && goals.searchedAll && goals.reached.members == [false])
            case .holds, .undecided: unexpected = true
            }
        case .checkerBug, .probeStop, .finished, .probeTemporal, .temporal, .skipped,
             .found, .finding, .stopped, .noInitialStates:
            unexpected = true
        }
    }

    private mutating func record(_ matches: Bool) {
        if !matches { unexpected = true }
        publications += 1
    }

    @Invariant var singlePublication: Bool {
        turn < (parallelMoves ? 12 : 8)
            || (turn == (parallelMoves ? 12 : 8) ? checker.graph.count == 0
                && !(checker.graph.count > 0 && checker.explore.exploration.outcome == .exhausted)
                : checker.graph == offered && (checker.graph.count > 0 && checker.explore.exploration.outcome == .exhausted))
    }

    @Invariant var ordered: Bool {
        checker.pendingClaim == (turn == (parallelMoves ? 13 : 9) ? 1 : (turn == (parallelMoves ? 15 : 10) ? 2 : 0))
            && checker.temporalBroken == (parallelMoves && turn == 14 ? 1 : (parallelMoves && turn == 16 ? 2 : 0))
    }

    @Invariant var publishedInOrder: Bool {
        // Sealing adds two extra outputs. Each confirmed verdict brings the next question or the final report.
        !unexpected && publications == turn + (turn >= (parallelMoves ? 13 : 9) ? 2 : 0)
            + (turn >= (parallelMoves ? 15 : 10) ? 1 : 0) + (turn == (parallelMoves ? 17 : 11) ? 1 : 0)
    }

    @Invariant var keepsFirstWitness: Bool {
        checker.temporalBrokeAny == (turn >= (parallelMoves ? 15 : 10))
            && checker.temporalTrace == (turn >= (parallelMoves ? 15 : 10) ? firstWitness : emptyTrace)
            && !checker.temporalOpen && !checker.temporalVacuous
    }

    @Temporal var finished: TemporalProperty { .eventually(turn == (parallelMoves ? 17 : 11)) }
}
