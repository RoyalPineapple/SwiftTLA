import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A simulation run returns the same result, throws the same error and tells its observer the
/// same things in the same order, for every way a walk and a run can end.
///
/// Every expected value here was derived by reading the simulator, not by running it:
/// each is marked UNCONFIRMED until a run confirms it.
struct SimulationRunOutcomeTests {
    /// Counts 0, 1, 2 and then has no enabled action. Its only property is `EventuallyThree`.
    private typealias Counter = SampledTemporalViolationModel.Machine

    private func counter() throws -> [Counter] { [try Counter.makeMachine()] }

    @Test("An initial state that breaks an invariant ends the run before any walk")
    func initialViolationEndsTheRun() throws {
        let initial = try ConstrainedInitialSafetySimulationModel.Machine.initialMachines()
        let run = observeSimulation(initial, maximumDepth: 1, traceCount: 3,
            checking: .init(properties: [.OnlyZero], checkDeadlock: false), using: FirstCandidateGenerator())
        #expect(run.failure == nil) // UNCONFIRMED
        #expect(run.ending == .violation) // UNCONFIRMED
        #expect(run.states.map { $0.state.value } == [1]) // UNCONFIRMED
        #expect(run.reported == [.violation]) // UNCONFIRMED
    }

    @Test("A successor that breaks an invariant ends the walk and the run")
    func successorViolationEndsTheRun() throws {
        let initial = try RevisitedStateCheckingLevelModel.Machine.makeMachine()
        let run = observeSimulation([initial], maximumDepth: 2, traceCount: 3,
            checking: .init(properties: [.BeforeThirdState], checkDeadlock: false), using: FirstCandidateGenerator())
        #expect(run.failure == nil) // UNCONFIRMED
        #expect(run.ending == .violation) // UNCONFIRMED
        #expect(run.states.count == 3) // UNCONFIRMED
        #expect(run.reported == [.violation]) // UNCONFIRMED
    }

    @Test("A state without a successor is a deadlock when deadlock is checked, and ends the run")
    func deadlockEndsTheRun() throws {
        let run = observeSimulation(try counter(), maximumDepth: 5, traceCount: 2,
            checking: .init(properties: [], checkDeadlock: true), using: FirstCandidateGenerator())
        #expect(run.failure == nil) // UNCONFIRMED
        #expect(run.ending == .deadlock) // UNCONFIRMED
        #expect(run.states.map { $0.state.value } == [0, 1, 2]) // UNCONFIRMED
        #expect(run.reported == [.deadlock]) // UNCONFIRMED
    }

    @Test("A dead end is inconclusive, and the run samples every requested walk")
    func deadEndRunsEveryWalk() throws {
        let run = observeSimulation(try counter(), maximumDepth: 5, traceCount: 2,
            checking: .init(properties: [], checkDeadlock: false), using: FirstCandidateGenerator())
        #expect(run.failure == nil) // UNCONFIRMED
        #expect(run.ending == .deadEnd) // UNCONFIRMED
        #expect(run.states.map { $0.state.value } == [0, 1, 2]) // UNCONFIRMED
        #expect(run.reported == [.deadEnd, .deadEnd]) // UNCONFIRMED
    }

    @Test("A walk cut at the maximum depth is inconclusive, and the run samples every requested walk")
    func maximumDepthRunsEveryWalk() throws {
        let run = observeSimulation(try counter(), maximumDepth: 2, traceCount: 3,
            checking: .init(properties: [], checkDeadlock: true), using: FirstCandidateGenerator())
        #expect(run.failure == nil) // UNCONFIRMED
        #expect(run.ending == .maximumDepth) // UNCONFIRMED
        #expect(run.states.map { $0.state.value } == [0, 1, 2]) // UNCONFIRMED
        #expect(run.reported == [.maximumDepth, .maximumDepth, .maximumDepth]) // UNCONFIRMED
    }

    @Test("A run of one walk reports that walk once and returns it")
    func oneWalkIsReportedOnce() throws {
        let run = observeSimulation(try counter(), maximumDepth: 1, traceCount: 1,
            checking: .init(properties: [], checkDeadlock: false), using: FirstCandidateGenerator())
        #expect(run.failure == nil) // UNCONFIRMED
        #expect(run.ending == .maximumDepth) // UNCONFIRMED
        #expect(run.states.map { $0.state.value } == [0, 1]) // UNCONFIRMED
        #expect(run.reported == [.maximumDepth]) // UNCONFIRMED
    }

    @Test("A temporal violation on a walk cut at the maximum depth ends the run")
    func temporalViolationAtMaximumDepthEndsTheRun() throws {
        let run = observeSimulation(try counter(), maximumDepth: 2, traceCount: 3,
            checking: .init(properties: [.EventuallyThree], checkDeadlock: false), using: FirstCandidateGenerator())
        #expect(run.failure == nil) // UNCONFIRMED
        #expect(run.ending == .temporalViolation) // UNCONFIRMED
        #expect(run.states.map { $0.state.value } == [0, 1, 2]) // UNCONFIRMED
        #expect(run.reported == [.temporalViolation]) // UNCONFIRMED
    }

    @Test("A temporal violation on a walk that reached a dead end ends the run")
    func temporalViolationAtDeadEndEndsTheRun() throws {
        let run = observeSimulation(try counter(), maximumDepth: 5, traceCount: 3,
            checking: .init(properties: [.EventuallyThree], checkDeadlock: false), using: FirstCandidateGenerator())
        #expect(run.failure == nil) // UNCONFIRMED
        #expect(run.ending == .temporalViolation) // UNCONFIRMED
        #expect(run.states.map { $0.state.value } == [0, 1, 2]) // UNCONFIRMED
        #expect(run.reported == [.temporalViolation]) // UNCONFIRMED
    }

    @Test("An evaluation failure during a walk is thrown and nothing is reported")
    func walkEvaluationFailureIsThrown() throws {
        let initial = try SingleCandidateDivisionFailureModel.Machine.makeMachine()
        let run = observeSimulation([initial], maximumDepth: 3, traceCount: 2,
            checking: .init(properties: [], checkDeadlock: false), using: FirstCandidateGenerator())
        #expect(run.result == nil) // UNCONFIRMED
        #expect(run.failure as? NativeMachineEvaluationError == .divisionByZero) // UNCONFIRMED
        #expect(run.reported.isEmpty) // UNCONFIRMED
    }

    @Test("An observer that throws on a walk's report ends the run with its error")
    func observerFailureOnAWalkIsThrown() throws {
        let first = observeSimulation(try counter(), maximumDepth: 5, traceCount: 3,
            checking: .init(properties: [], checkDeadlock: false), failingReport: 1, using: FirstCandidateGenerator())
        #expect(first.result == nil) // UNCONFIRMED
        #expect(first.failure is ObserverFailure) // UNCONFIRMED
        #expect(first.reported == [.deadEnd]) // UNCONFIRMED

        let second = observeSimulation(try counter(), maximumDepth: 5, traceCount: 3,
            checking: .init(properties: [], checkDeadlock: false), failingReport: 2, using: FirstCandidateGenerator())
        #expect(second.result == nil) // UNCONFIRMED
        #expect(second.failure is ObserverFailure) // UNCONFIRMED
        #expect(second.reported == [.deadEnd, .deadEnd]) // UNCONFIRMED
    }

    @Test("An observer that throws on an initial violation ends the run with its error")
    func observerFailureOnAnInitialViolationIsThrown() throws {
        let initial = try ConstrainedInitialSafetySimulationModel.Machine.initialMachines()
        let run = observeSimulation(initial, maximumDepth: 1, traceCount: 1,
            checking: .init(properties: [.OnlyZero], checkDeadlock: false), failingReport: 1,
            using: FirstCandidateGenerator())
        #expect(run.result == nil) // UNCONFIRMED
        #expect(run.failure is ObserverFailure) // UNCONFIRMED
        #expect(run.reported == [.violation]) // UNCONFIRMED
    }

    @Test("A run without an initial state throws and nothing is reported")
    func noInitialStateIsThrown() throws {
        let run = observeSimulation([Counter](), maximumDepth: 1, traceCount: 1,
            checking: .init(properties: [], checkDeadlock: false), using: FirstCandidateGenerator())
        #expect(run.result == nil) // UNCONFIRMED
        #expect(run.failure as? ExplorationError == .noInitialStates) // UNCONFIRMED
        #expect(run.reported.isEmpty) // UNCONFIRMED
    }

    @Test("A trace count or a depth below one is refused before anything runs, the trace count first")
    func invalidArgumentsAreRefused() throws {
        let checking = ModelChecks<Counter.Property>(properties: [], checkDeadlock: false)
        let noTraces = observeSimulation(try counter(), maximumDepth: 0, traceCount: 0, checking: checking,
            using: FirstCandidateGenerator())
        #expect(noTraces.failure as? ExplorationError == .invalidSimulationTraceCount(0)) // UNCONFIRMED
        let noDepth = observeSimulation(try counter(), maximumDepth: 0, traceCount: 1, checking: checking,
            using: FirstCandidateGenerator())
        #expect(noDepth.failure as? ExplorationError == .invalidSimulationDepth(0)) // UNCONFIRMED
        #expect(noTraces.reported.isEmpty && noDepth.reported.isEmpty) // UNCONFIRMED
    }
}
