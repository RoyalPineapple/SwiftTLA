import SwiftTLA
import SwiftTLAMacros

/// A process that chooses phase 1 or 2 and then finishes only from phase 1, held by an owner whose invariant says the
/// process never finishes. By hand: level 2 has phase 1 and phase 2. Expanding phase 1 reaches phase 3, which breaks
/// the invariant with a trace of three states. Phase 2, later in the same level, has no move while its process is
/// unfinished: a stop with a trace of two, so with deadlock checked the stop is the finding (today's checker's
/// shorter-stop rule, RootShortestStopTests). Without deadlock checking the violation stands.
@TLAModel
struct PlantedShorterStopProcess {
    private(set) var phase = 0

    @Process private static func run() async throws {
        try await choose()
        try await finish()
    }

    @Step private mutating func choose() throws {
        let branch = try #oneOf(1...2)
        phase = branch
    }

    @Step private mutating func finish() throws {
        try #when(phase == 1)
        phase = 3
    }
}

@TLAModel
struct PlantedShorterStop {
    @Owned private(set) var job = PlantedShorterStopProcess()

    @Invariant var neverFinished: Bool { job.phase != 3 }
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
