import SwiftTLA
import SwiftTLAMacros

// The smallest witnesses of the review of the temporal stage (soundness/review-681/REPORT.md): each catches a
// mutant that the other cases miss. Worked by hand; the review's random graphs agree with TLC on each shape.

/// One state that only stutters, where the trigger holds from the start. By hand: the trigger is met at the start
/// and the goal never is, so `zeroLeadsToOne` is violated (mutant M3: a trigger in the start state ignored).
@TLAModel
struct PlantedTriggerAtStart {
    private(set) var value = 0

    @Fair @Action mutating func stay() throws {
        value = 0
    }

    @Temporal var zeroLeadsToOne: TemporalProperty { .leadsTo(value == 0, value == 1) }
}

/// 0 → 1 with a fair step, then the behavior stays at 1. By hand: the trigger is met at 1, after the start, and the
/// goal never is, so `oneLeadsToTwo` is violated (mutant M17: triggers looked for only at the starts).
@TLAModel
struct PlantedTriggerLater {
    private(set) var value = 0

    @Fair @Action mutating func step() throws {
        try #when(value == 0)
        value = 1
    }

    @Temporal var oneLeadsToTwo: TemporalProperty { .leadsTo(value == 1, value == 2) }
}

/// 0 ↔ 1 for ever under a strongly fair swap. By hand: every behavior keeps leaving 1, so it never stays at 1:
/// `settlesAtOne` is violated (mutant M4: loops for `<>[]P` looked for only where P is false).
@TLAModel
struct PlantedSwapForEver {
    private(set) var value = 0

    @Fair(.strong) @Action mutating func swap() throws {
        value = 1 - value
    }

    @Temporal var settlesAtOne: TemporalProperty { .eventuallyAlways(value == 1) }
}

/// Phases 0 ↔ 1 by a fair toggle; unfair moves 1 → 2 → 0; `finish`, strongly fair, works only at 2. By hand: the
/// behavior that toggles between 0 and 1 for ever is fair (finish is never enabled on it), so `finishes` is violated.
/// The fair group {0, 1, 2} fails strong fairness, and only the retry without 2 finds the loop 0, 1 (mutant M19: a
/// group that fails strong fairness rejected without a retry).
@TLAModel
struct PlantedStrongRetry {
    private(set) var phase = 0
    private(set) var done = false

    @Fair @Action mutating func toggle() throws {
        try #when(!done && phase < 2)
        phase = 1 - phase
    }

    @Action mutating func up() throws {
        try #when(!done && phase == 1)
        phase = 2
    }

    @Action mutating func down() throws {
        try #when(!done && phase == 2)
        phase = 0
    }

    @Fair(.strong) @Action mutating func finish() throws {
        try #when(!done && phase == 2)
        done = true
    }

    @Eventually var finishes: Bool { done }
}

/// At 1 the fair `move` goes to 0 or stays at 1. By hand: staying changes nothing, so it does not keep the promise;
/// `move` stays enabled at 1 until it goes to 0: `reachesZero` holds (mutant M12: a self-loop counted as taken).
@TLAModel
struct PlantedSelfLoopTake {
    private(set) var value = 1

    @Fair @Action mutating func move() throws {
        try #when(value == 1)
        let next = try #oneOf([0, 1])
        value = next
    }

    @Eventually var reachesZero: Bool { value == 0 }
}

/// The review's F1: `spin`, fair, flips `junk` at phase 0; `go`, unfair, moves to phase 1; the view shows only the
/// phase. By hand (and TLC, with or without the view): spinning for ever is fair and never reaches phase 1, so
/// `reaches` is violated. Under the view the spin is a move onto the same state, so no check of the view's graph can
/// say held: both checkers must say undecided.
@TLAModel
struct PlantedViewSpin {
    private(set) var phase = 0
    private(set) var junk = 0

    @Fair @Action mutating func spin() throws {
        try #when(phase == 0)
        junk = 1 - junk
    }

    @Action mutating func go() throws {
        try #when(phase == 0)
        phase = 1
    }

    @Eventually var reaches: Bool { phase == 1 }
    @StateView var phaseOnly: Int { phase }
}

/// The view hides the field the claim reads. By hand: `junk` reaches 2, so `staysLow` is violated; the view's graph
/// never sees it, so both checkers must say undecided.
@TLAModel
struct PlantedViewHidden {
    private(set) var junk = 0

    @Action mutating func bump() throws {
        try #when(junk < 2)
        junk += 1
    }

    @Temporal var staysLow: TemporalProperty { .always(junk < 2) }
    @StateView var nothing: Int { 0 }
}

/// 0 → 1, and 1 breaks the invariant. With a budget of one state, 1 is past the budget. By hand: the arrival is
/// still checked, so the invariant is violated with trace [0, 1] (review R1: the finding lost at the budget).
@TLAModel
struct PlantedBreakPastLimit {
    private(set) var value = 0

    @Action mutating func up() throws {
        try #when(value == 0)
        value = 1
    }

    @Invariant var belowOne: Bool { value < 1 }
}

/// A process that chooses phase 1, 2 or 5, then moves on: 1 to 3, 2 to one of ten new phases, and 5 never (an
/// unfinished process with no move: a stop). Its owner's invariant says 3 is never reached. With a budget of six
/// states the budget runs out at 2's second arrival, inside the level of the first finding. By hand, as today's
/// checker: the rest of the level is still asked whether it stops, and 5 does, so the lead is the stop, trace
/// [0, 5] (review R2: the budget changed the lead).
@TLAModel
struct PlantedStopPastLimitProcess {
    private(set) var phase = 0

    @Process private static func run() async throws {
        try await choose()
        try await moveOn()
    }

    @Step private mutating func choose() throws {
        let branch = try #oneOf([1, 2, 5])
        phase = branch
    }

    @Step private mutating func moveOn() throws {
        try #when(phase != 5)
        let k = try #oneOf(0..<10)
        phase = phase == 1 ? 3 : 10 + k
    }
}

@TLAModel
struct PlantedStopPastLimit {
    @Owned private(set) var job = PlantedStopPastLimitProcess()

    @Invariant var neverThree: Bool { job.phase != 3 }
}

/// 0 picks 1 or 5; 1 moves to 3, which breaks the invariant; 5 has no move and stops. With a budget of three states,
/// 3 is the first finding and also the arrival past the budget. By hand, as today's checker does: 3 is still checked,
/// and the rest of its source's level is still asked whether it stops; 5 does, so the lead is the stop, trace [0, 5]
/// (recheck R2b: the window was opened only after the budget had ended the search).
@TLAModel
struct PlantedFirstFindingPastLimitProcess {
    private(set) var phase = 0

    @Process private static func run() async throws {
        try await choose()
        try await moveOn()
    }

    @Step private mutating func choose() throws {
        let branch = try #oneOf([1, 5])
        phase = branch
    }

    @Step private mutating func moveOn() throws {
        try #when(phase == 1)
        phase = 3
    }
}

@TLAModel
struct PlantedFirstFindingPastLimit {
    @Owned private(set) var job = PlantedFirstFindingPastLimitProcess()

    @Invariant var neverThree: Bool { job.phase != 3 }
}

/// Under the view `p * 2 + k`, the state (0, 1, 1) that weakly fair `a` reaches from (0, 0, 0) folds onto (0, 1, 0),
/// which unfair `b` reached first, so the edge between them is labelled `a`. The loop (0,0,0) b (0,1,0) c (0,0,0)
/// never takes `a`, which is enabled all along, so it is not fair. By hand (and TLC without the view): every fair
/// behavior takes `a` and reaches p = 1, so `reaches` holds; under the view neither checker may say violated
/// (recheck G1).
@TLAModel
struct PlantedViewLabel {
    private(set) var p = 0
    private(set) var k = 0
    private(set) var j = 0

    @Action mutating func b() throws {
        try #when(p == 0 && k == 0 && j == 0)
        k = 1
    }

    @Fair @Action mutating func a() throws {
        try #when(p == 0)
        if k == 0 {
            k = 1
            j = 1
        } else {
            p = 1
        }
    }

    @Action mutating func c() throws {
        try #when(p == 0 && k == 1 && j == 0)
        k = 0
    }

    @Eventually var reaches: Bool { p == 1 }
    @StateView var folded: Int { p * 2 + k }
}
