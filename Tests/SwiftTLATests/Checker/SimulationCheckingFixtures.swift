import SwiftTLA
import SwiftTLAMacros

/// `value` counts up forever, so the third state of every walk breaks `BeforeThirdState`.
@TLAName("SimulationDepthCounter") @TLAModel
struct SimulationDepthCounterModel {
    private(set) var value: Int = 0

    @Action mutating func loop() {
        value += 1
    }

    @TLAName("BeforeThirdState") @Invariant var beforeThirdState: Bool { value < 2 }
}

@TLAName("CandidateSafetySimulation") @TLAModel
struct CandidateSafetySimulationModel {
    private(set) var value: Int = 2

    @Action mutating func choose() throws {
        let selected = try #oneOf(0...1)
        value = selected
    }

    @TLAName("NonZero") @Invariant var nonzero: Bool { value != 0 }
}

struct LastCandidateGenerator: RandomNumberGenerator {
    mutating func next() -> UInt64 { .max }
}

/// A model with state and no steps. The constraint excludes the start at 1, which still breaks `OnlyZero`.
@TLAName("ConstrainedInitialSafetySimulation") @TLAModel
struct ConstrainedInitialSafetySimulationModel {
    private(set) var value: Int = #anyOf(0...1)

    @Constraint var atZero: Bool { value == 0 }
    @TLAName("OnlyZero") @Invariant var onlyZero: Bool { value == 0 }
}

struct FirstCandidateGenerator: RandomNumberGenerator {
    mutating func next() -> UInt64 { 0 }
}

/// From 2 either choice is safe; from the chosen value the next step writes -1, which breaks `NonNegative`.
@TLAName("LaterTraceSafetySimulation") @TLAModel
struct LaterTraceSafetySimulationModel {
    private(set) var value: Int = 2

    @Action mutating func choose() throws {
        try #when(value != 0)
        let choice = try #oneOf(0...1)
        value = value == 2 ? choice : -1
    }

    @TLAName("NonNegative") @Invariant var nonNegative: Bool { value >= 0 }
}

extension LaterTraceSafetySimulationModel {
    static func scenarios() -> [CheckRequest<Machine>] {
        [.init("sampled", checking: [.NonNegative], deadlock: nil, checkingMode: .simulation(traces: 2, maximumDepth: 2))]
    }
}

struct LaterTraceCandidateGenerator: RandomNumberGenerator {
    private var draws = 0

    mutating func next() -> UInt64 {
        defer { draws += 1 }
        return draws < 2 ? 0 : .max
    }
}

/// `value` stops at 2, so a sampled trace violates `EventuallyThree`.
@TLAName("SampledTemporalViolation") @TLAModel
struct SampledTemporalViolationModel {
    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }

    @TLAName("EventuallyThree") @Temporal var eventuallyThree: TemporalProperty { .eventually(value == 3) }
}

extension SampledTemporalViolationModel {
    static func scenarios() -> [CheckRequest<Machine>] {
        [.init("sampled", checking: [.EventuallyThree], expectingViolations: [.EventuallyThree], deadlock: nil,
              checkingMode: .simulation(traces: 1, maximumDepth: 2))]
    }
}

@TLAName("SampledTemporalNonproof") @TLAModel
struct SampledTemporalNonproofModel {
    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try #when(value == 0)
        value = 1
    }

    @TLAName("EventuallyZero") @Temporal var eventuallyZero: TemporalProperty { .eventually(value == 0) }
}

extension SampledTemporalNonproofModel {
    static func scenarios() -> [CheckRequest<Machine>] {
        [.init("sampled", checking: [.EventuallyZero], deadlock: nil, checkingMode: .simulation(traces: 1, maximumDepth: 1))]
    }
}

/// The constraint omits the state after the fair `advance`, but `advance` stays enabled.
@TLAName("SampledFairTemporal") @TLAModel
struct SampledFairTemporalModel {
    private(set) var value: Int = 0

    @Fair @Action mutating func advance() throws {
        try #when(value == 0)
        value = 1
    }

    @Action mutating func stay() throws {
        try #when(true)
    }

    @Constraint var atZero: Bool { value == 0 }
    @TLAName("EventuallyOne") @Temporal var eventuallyOne: TemporalProperty { .eventually(value == 1) }
}

extension SampledFairTemporalModel {
    static func scenarios() -> [CheckRequest<Machine>] {
        [.init("sampled", checking: [.EventuallyOne], deadlock: nil, checkingMode: .simulation(traces: 1, maximumDepth: 1))]
    }
}

@TLAName("SampledFairTemporalViolation") @TLAModel
struct SampledFairTemporalViolationModel {
    private(set) var value: Int = 0

    @Fair @Action mutating func advance() throws {
        try #when(value == 0)
        value = 1
    }

    @TLAName("EventuallyTwo") @Temporal var eventuallyTwo: TemporalProperty { .eventually(value == 2) }
}

extension SampledFairTemporalViolationModel {
    static func scenarios() -> [CheckRequest<Machine>] {
        [.init("sampled", checking: [.EventuallyTwo], expectingViolations: [.EventuallyTwo], deadlock: nil,
              checkingMode: .simulation(traces: 1, maximumDepth: 1))]
    }
}
