import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum RevisitedStateCheckingLevelModel {
    @_FixtureState struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case loop
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RevisitedStateCheckingLevel") { state, checkingScope in
            Do(Action.loop) { Assign(state.value, to: state.value) }
            Invariant("BeforeThirdState") { checkingScope.checkingLevel < 3 }
        }
    }
}

@TLAModel(named: "CandidateSafetySimulation")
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

@TLAModel(.fixture)
enum ConstrainedInitialSafetySimulationModel {
    @_FixtureState struct State { var value: Int }
    enum Action: Hashable, Sendable {}
    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConstrainedInitialSafetySimulation") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope, value: .oneOf(IntRange(0, through: 1)))
            let value = state.value
            Constraint(value == 0)
            Invariant("OnlyZero") { value == 0 }
        }
    }
}

struct FirstCandidateGenerator: RandomNumberGenerator {
    mutating func next() -> UInt64 { 0 }
}

@TLAModel(.fixture)
enum LaterTraceSafetySimulationModel {
    @_FixtureState struct State {
        var value: Int = 2
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "LaterTraceSafetySimulation") { state, checkingScope in
            Do(Action.choose) {
                Guard(state.value != 0)
                With(IntRange(0, through: 1)) { choice in
                    Assign(state.value, to: If(state.value == 2, then: choice, else: -1))
                }
            }
            let NonNegative = Invariant { state.value >= 0 && checkingScope.checkingLevel <= 3 }
            Validation("sampled") {}.checking(only: [NonNegative])
                .checkingDeadlock(false).simulating(traces: 2, maximumDepth: 2)
        }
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
@TLAModel(named: "SampledTemporalViolation")
struct SampledTemporalViolationModel {
    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }

    @TLAName("EventuallyThree") @Temporal var eventuallyThree: TemporalProperty { .eventually(value == 3) }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("sampled", checking: [.EventuallyThree], expectingViolations: [.EventuallyThree], deadlock: nil,
              checkingMode: .simulation(traces: 1, maximumDepth: 2))]
    }
}

@TLAModel(named: "SampledTemporalNonproof")
struct SampledTemporalNonproofModel {
    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try #when(value == 0)
        value = 1
    }

    @TLAName("EventuallyZero") @Temporal var eventuallyZero: TemporalProperty { .eventually(value == 0) }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("sampled", checking: [.EventuallyZero], deadlock: nil, checkingMode: .simulation(traces: 1, maximumDepth: 1))]
    }
}

/// The constraint omits the state after the fair `advance`, but `advance` stays enabled.
@TLAModel(named: "SampledFairTemporal")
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

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("sampled", checking: [.EventuallyOne], deadlock: nil, checkingMode: .simulation(traces: 1, maximumDepth: 1))]
    }
}

@TLAModel(named: "SampledFairTemporalViolation")
struct SampledFairTemporalViolationModel {
    private(set) var value: Int = 0

    @Fair @Action mutating func advance() throws {
        try #when(value == 0)
        value = 1
    }

    @TLAName("EventuallyTwo") @Temporal var eventuallyTwo: TemporalProperty { .eventually(value == 2) }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("sampled", checking: [.EventuallyTwo], expectingViolations: [.EventuallyTwo], deadlock: nil,
              checkingMode: .simulation(traces: 1, maximumDepth: 1))]
    }
}
