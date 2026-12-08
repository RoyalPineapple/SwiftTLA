import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum RevisitedStateCheckingLevelModel {
    struct State {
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

@TLAModel
enum CandidateSafetySimulationModel {
    struct State {
        var value: Int = 2
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CandidateSafetySimulation") { state in
            Do(Action.choose) {
                With(IntRange(0, through: 1)) { choice in
                    Assign(state.value, to: choice)
                }
            }
            Invariant("NonZero") { state.value != 0 }
        }
    }
}

struct LastCandidateGenerator: RandomNumberGenerator {
    mutating func next() -> UInt64 { .max }
}

@TLAModel
enum ConstrainedInitialSafetySimulationModel {
    struct State { var value: Int }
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

@TLAModel
enum LaterTraceSafetySimulationModel {
    struct State {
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
            let sampled = Validation {}.checking(only: [NonNegative])
                .checkingDeadlock(false).simulating(traces: 2, maximumDepth: 2)
            sampled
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

@TLAModel
enum SampledTemporalViolationModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SampledTemporalViolation") { state in
            Do(Action.advance, when: state.value < 2) { Assign(state.value, to: state.value + 1) }
            let EventuallyThree = Temporal(.eventually(state.value == 3))
            let sampled = Validation {}.checking(only: [EventuallyThree])
                .checkingDeadlock(false).simulating(traces: 1, maximumDepth: 2)
                .expect(EventuallyThree, .violated)
            sampled
        }
    }
}

@TLAModel
enum SampledTemporalNonproofModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SampledTemporalNonproof") { state in
            Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 1) }
            let EventuallyZero = Temporal(.eventually(state.value == 0))
            let sampled = Validation {}.checking(only: [EventuallyZero])
                .checkingDeadlock(false).simulating(traces: 1, maximumDepth: 1)
            sampled
        }
    }
}

@TLAModel
enum SampledFairTemporalModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SampledFairTemporal") { state in
            let advance = Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 1) }
            let stay = Do(Action.stay) { Skip() }
            advance
            stay
            WeakFairness(advance)
            Constraint(state.value == 0)
            let EventuallyOne = Temporal(.eventually(state.value == 1))
            let sampled = Validation {}.checking(only: [EventuallyOne])
                .checkingDeadlock(false).simulating(traces: 1, maximumDepth: 1)
            sampled
        }
    }
}

@TLAModel
enum SampledFairTemporalViolationModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SampledFairTemporalViolation") { state in
            let advance = Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 1) }
            advance
            WeakFairness(advance)
            let EventuallyTwo = Temporal(.eventually(state.value == 2))
            let sampled = Validation {}.checking(only: [EventuallyTwo])
                .checkingDeadlock(false).simulating(traces: 1, maximumDepth: 1)
                .expect(EventuallyTwo, .violated)
            sampled
        }
    }
}
