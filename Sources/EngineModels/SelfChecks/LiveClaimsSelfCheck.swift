import SwiftTLA
import SwiftTLAMacros

/// Two claims on the one-state graph of the explicit loop in TemporalCases problem 22. The only named edge
/// returns to 1. Its weak fairness rules out a witness made entirely of implicit stutter.
/// Eventually 1 holds. Eventually 2 fails and the author must confirm physical slot 1.
@TLAModel
struct LiveClaimsSelfCheck {
    let withholdConfirmation: Bool
    @Owned private(set) var checker: Checker
    @Owned private(set) var judge = TemporalJudge()

    // The first ten author actions close the row. The next seals it. The judge then takes its own internal steps.
    private(set) var turn = 0
    private(set) var publications = 0
    private(set) var slots: [Int] = []
    var offered: StateGraph { StateGraph(count: 1, offsets: [0, slots.count], targets: slots, initial: [1]) }
    private(set) var claim = 0
    private(set) var requested = false
    private(set) var answered = false
    private(set) var status: TemporalStatus = .unavailable
    private(set) var trace = Trace(path: [], loop: [], edges: [])
    private(set) var confirmed = false
    private(set) var waiting = false
    private(set) var delivered = 0
    private(set) var reported = false
    private(set) var fault = false

    init(withholdConfirmation: Bool) {
        self.withholdConfirmation = withholdConfirmation
        checker = Checker(budget: 2, goals: 1, invariants: 1, usesView: false, frozenFields: 0,
                          shorterStops: false, stopOnViolation: false, stopOnReachability: false,
                          retainGraph: true, temporalClaims: 2)
    }

    var expected: Trace { Trace(path: [1], loop: [1], edges: [1]) }
    var emptyTrace: Trace { Trace(path: [], loop: [], edges: []) }

    /// The author supplies the graph through ordinary discovery and the two predicate tables
    /// through the judge's actual requests. Only the judge can supply a status and witness.
    @Fair @Action mutating func advance() throws {
        try #when(turn <= 11 || turn == 14
                  || ((turn == 12 || turn == 15) && requested)
                  || ((turn == 13 || turn == 16) && answered)
                  || (turn == 17 && waiting && !withholdConfirmation))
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
        } else if turn == 7 {
            try checker.arrive(changed: FieldSet(members: []), containsGoal: FieldSet(members: []), permitted: true)
        } else if turn == 8 {
            try checker.identity(seen: 1, moved: false)
        } else if turn == 9 {
            try checker.expanded(stoppedWithMoves: false, stoppedWithout: false)
        } else if turn == 10 {
            try checker.sealed(graph: offered, projected: [])
        } else if turn == 11 || turn == 14 {
            let fairness = Fairness(strong: [false], takes: [true], enabled: [true])
            let input = TemporalGraph(graph: offered, fairness: fairness, stateRanks: [1], actionRanks: [2, 1])
            judge.judge(input: input, formula: [TemporalClause(kind: .eventually, children: 0)],
                        safetyPrefixes: false, fairnessAvailable: true)
            requested = false
            answered = false
        } else if turn == 12 || turn == 15 {
            try judge.evaluated(TemporalNode(kind: .eventually, children: 0, states: [claim == 1], moves: [], trigger: []))
        } else if turn == 13 || turn == 16 {
            try checker.judged(status: status, trace: trace)
        } else {
            try checker.stepped(taken: waiting)
            confirmed = true
        }
        turn += 1
    }

    @Outputs(of: \Self.judge)
    private mutating func receive(_ output: TemporalJudge.Output) {
        switch output {
        case .evaluate(let index, let mask, let safety):
            fault = fault || requested || answered || index != 1 || mask.members != [true] || safety
            requested = true
        case .trigger:
            fault = true
        case .answer(let reply):
            fault = fault || !requested || answered
                || !((claim == 1 && reply.status == .satisfied && reply.trace == emptyTrace)
                     || (claim == 2 && reply.status == .violated && reply.trace == expected))
            status = reply.status
            trace = reply.trace
            answered = true
        }
    }

    @Outputs(of: \Self.checker)
    private mutating func observe(_ output: Checker.Output) {
        switch output {
        case .initialStates: record(publications == 0)
        case .checkConstraint: record(publications == 1)
        case .reachability: record(publications == 2)
        case .invariants: record(publications == 3)
        case .lookUpIdentity: record(publications == 4 || publications == 7)
        case .retained(let state):
            record(publications == 8 && state.number == 1)
            slots.append(state.number)
        case .admitted(let state): record(publications == 5 && state.number == 1)
        case .expand(let state): record(publications == 6 && state.number == 1)
        case .topology: record(publications == 9 && slots == [1])
        case .findings(let found):
            record(publications == 10 && found.sources.isEmpty && found.firstBreaks == [0]
                   && found.stop == 0 && found.lead == 0 && found.leadStop == 0)
        case .fairness(let explored):
            record(publications == 11 && explored.count == 1 && explored.initial == [1]
                   && explored.offsets == [0, 1] && explored.targets == [1])
        case .temporalClaim(let number):
            record((publications == 12 && number.number == 1) || (publications == 14 && number.number == 2))
            claim = number.number
        case .confirm(let from, let to, let edge):
            record(publications == 15 && answered && !waiting && delivered == 1 && claim == 2
                   && from.number == 1 && to.number == 1 && edge == 1 && trace == expected)
            waiting = from.number == 1 && to.number == 1 && edge == 1
        case .temporalVerdict(let number, let decision, let replayed):
            record(answered && number.number == claim && claim == delivered + 1
                   && decision == status && replayed == trace
                   && ((publications == 13 && claim == 1) || (publications == 16 && claim == 2 && waiting)))
            delivered += 1
        case .verdict(let verdict, let goals):
            switch verdict {
            case .broken(let witness):
                record(publications == 17 && !reported && delivered == 2 && witness == expected
                       && goals.searchedAll && goals.reached.members == [false])
                reported = true
            case .holds, .undecided: fault = true
            }
        case .checkerBug, .probeStop, .finished, .probeTemporal, .temporal, .skipped,
             .found, .finding, .stopped, .noInitialStates:
            fault = true
        }
    }

    private mutating func record(_ matches: Bool) {
        if !matches { fault = true }
        publications += 1
    }

    @Invariant var exactAnswers: Bool {
        !fault && delivered == (turn == 18 ? 2 : (turn >= 14 ? 1 : 0)) && reported == (turn == 18)
            && (turn < 10 || (turn == 10 ? checker.graph.count == 0 && !(checker.graph.count > 0 && checker.explore.exploration.outcome == .exhausted)
                : (checker.graph.count > 0 && checker.explore.exploration.outcome == .exhausted) && checker.graph == offered))
    }

    @Invariant var confirmsBeforeReporting: Bool {
        checker.temporalBrokeAny == confirmed && checker.temporalTrace == (confirmed ? expected : emptyTrace)
            && !checker.temporalOpen && !checker.temporalVacuous
            && (turn != 17 || (waiting && checker.pendingClaim == 0 && checker.temporalBroken == 2
                && checker.replay.replaying && checker.replay.step == 0 && checker.replay.trace == expected))
    }

    @Eventually var answeredBoth: Bool { reported }
}
