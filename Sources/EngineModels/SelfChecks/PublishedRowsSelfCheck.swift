import SwiftTLA
import SwiftTLAMacros

/// ExportBridge. Only the writer's sole slot can be corrupted. The retained
/// destination observed before publication is also the concrete replay oracle.
/// This fixture deliberately includes an author who lies about confirmation.
@TLAModel
struct PublishedRowsSelfCheck {
    let forge: Bool
    let lie: Bool
    @Owned private(set) var checker: Checker
    private(set) var turn = 0
    private(set) var requests = 0
    private(set) var roots: [Int] = []
    private(set) var committed: [Int] = []
    private(set) var ends: [Int] = [0]
    private(set) var confirmation = false
    private(set) var rejected = false
    private(set) var verdict = false
    private(set) var fault = false

    init(forge: Bool, lie: Bool) {
        self.forge = forge
        self.lie = lie
        checker = Checker(budget: 3, goals: 1, invariants: 1, usesView: false, frozenFields: 0,
                          shorterStops: false, stopOnViolation: false, stopOnReachability: false,
                          retainGraph: true, temporalClaims: 1)
    }

    var request: Trace { Trace(path: [1], loop: [1], edges: [1]) }

    @Fair @Action mutating func advance() throws {
        try #when(turn < 18 || (turn == 18 && confirmation))
        if turn == 0 {
            try checker.start()
        } else if turn == 1 || turn == 6 || turn == 12 {
            try checker.arrive(changed: FieldSet(members: []), containsGoal: FieldSet(members: []), permitted: true)
        } else if turn == 2 || turn == 7 {
            try checker.constraint(holds: true)
        } else if turn == 3 || turn == 8 {
            try checker.observedGoals(found: GoalSet(members: [false]))
        } else if turn == 4 || turn == 9 {
            try checker.safety(broken: InvariantSet(members: [false]))
        } else if turn == 5 || turn == 10 {
            try checker.identity(seen: 0, moved: false)
        } else if turn == 11 {
            try checker.initialsDone()
        } else if turn == 13 {
            try checker.identity(seen: 2, moved: false)
        } else if turn == 14 || turn == 15 {
            try checker.expanded(stoppedWithMoves: false, stoppedWithout: false)
            ends.append(committed.count)
        } else if turn == 16 {
            let offered = StateGraph(count: 2, offsets: ends, targets: forge ? [1] : committed, initial: roots)
            try checker.sealed(graph: offered, projected: [])
        } else if turn == 17 {
            try checker.judged(status: .violated, trace: request)
        } else {
            // The truthful caller consults the arrival before corruption, never checker.graph.
            try checker.stepped(taken: lie || committed == [1])
        }
        turn += 1
    }

    /// After either kind of rejection, leave both late answers in the input domain.
    @Action mutating func late(@In([false, true]) taken: Bool) throws {
        try #when(rejected)
        try checker.stepped(taken: taken)
        fault = true
    }

    @Outputs(of: \Self.checker)
    private mutating func observe(_ output: Checker.Output) {
        switch output {
        case .admitted(let state): roots.append(state.number)
        case .retained(let state): committed.append(state.number)
        case .topology:
            requests += 1
            if roots != [1, 2] || committed != [2] { fault = true }
        case .confirm(let from, let to, let edge):
            if from.number != 1 || to.number != 1 || edge != 1 || confirmation { fault = true }
            confirmation = true
        case .checkerBug: rejected = true
        case .verdict(let result, let goals):
            switch result {
            case .broken(let witness):
                if witness != request || !goals.searchedAll { fault = true }
                verdict = true
            case .holds, .undecided: fault = true
            }
        case .initialStates, .expand, .checkConstraint, .reachability, .invariants, .lookUpIdentity,
             .findings, .fairness, .temporalClaim, .temporalVerdict: break
        case .probeStop, .finished, .probeTemporal, .temporal, .skipped,
             .evaluate, .trigger, .analysis, .found, .finding, .stopped, .noInitialStates: fault = true
        }
    }

    /// The graph-local checks can reject the honest graph's wrong endpoint immediately.
    /// The forged graph needs a concrete refusal for exactly that same alleged self-loop.
    @Invariant var expectedProtocol: Bool {
        !fault && requests == (turn < 16 ? 0 : 1)
            && (turn < 18 || (confirmation == forge && rejected == (!forge || (turn == 19 && !lie))
            && verdict == (turn == 19 && lie) && checker.temporalStatus == (verdict ? .violated : .satisfied)
            && checker.replay.replaying == (turn == 18 && forge)))
    }

    /// Compare to the original decision, independently of the sealed rows and the answer.
    @Invariant var storedAsAdmitted: Bool {
        turn < 17 || (checker.graph.initial == [1, 2] && checker.graph.offsets == [0, 1, 1]
            && checker.graph.targets == committed && committed == [2])
    }

    @Invariant var noPublishedLie: Bool {
        checker.temporalStatus != .violated || (checker.temporalTrace == request && committed == [1])
    }
}
