import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ShortestStopProcess {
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
struct ShortestStopOwner {
    @Owned private(set) var job = ShortestStopProcess()

    @Invariant var neverFinished: Bool { job.phase != 3 }
}

/// Two debug values, one class: only the count is seen.
@TLAModel
struct ShortestStopChime {
    private(set) var count = 0
    private(set) var debug = 0

    @Action mutating func ring() throws -> Int {
        try #when(count < 2)
        let bit = try #oneOf(0...1)
        debug = bit
        count += 1
        return count
    }
}

@Fair @TLAModel
struct ShortestStopRinger {
    @Linked var chime: ShortestStopChime
    private(set) var phase = 0
    private(set) var rung = 0

    @Process private mutating func run() async throws {
        try await choose()
        try await finish()
        rung = try await chime.ring()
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

/// The shorter stop of ShortestStopOwner, beside a linked member that reduces.
@TLAModel
struct ReducedShortestStopOwner {
    @Linked var chime = ShortestStopChime()
    @Owned private(set) var job = ShortestStopRinger(chime: \Self.$chime)

    @Invariant var neverFinished: Bool { job.phase != 3 }
}

/// The first branch reaches phase 4 and then phase 5; the second branch stops. The constraint excludes phase 4, so a
/// check probes its temporal properties there.
@TLAModel
struct StoppingProcess {
    private(set) var phase = 0

    @Constraint var belowFour: Bool { phase != 4 }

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
        let next = try #oneOf(4...5)
        phase = next
    }
}

/// Phase 4 fails a temporal property and phase 5 an invariant, and both arrive from the source that the stop replaces.
@TLAModel
struct TemporalShortestStopOwner {
    @Owned private(set) var job = StoppingProcess()

    @Invariant var neverFive: Bool { job.phase != 5 }
    @Temporal var neverFour: TemporalProperty { .always(job.phase != 4) }
}

/// The first branch reaches phase 4 and then phase 5; the second branch finishes without stopping.
@TLAModel
struct UnstoppedProcess {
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
        if phase == 1 {
            let next = try #oneOf(4...5)
            phase = next
        } else {
            phase = 6
        }
    }
}

@TLAModel
struct UnstoppedOwner {
    @Owned private(set) var job = UnstoppedProcess()

    @Invariant var neverFive: Bool { job.phase != 5 }
}
