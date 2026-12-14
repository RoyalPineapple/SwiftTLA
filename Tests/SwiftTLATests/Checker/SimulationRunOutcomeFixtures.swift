@testable import SwiftTLA
@testable import SwiftTLACompiler

/// How one sampled walk, or a whole simulation run, ended.
enum SampledEnding: Equatable, Sendable {
    case violation, deadlock, temporalViolation, maximumDepth, deadEnd
}

func sampledEnding<Machine: StateMachine>(_ result: NativeSimulationResult<Machine>) -> SampledEnding {
    switch result {
    case .counterexample(let witness): return witness.violations == [.deadlock] ? .deadlock : .violation
    case .temporalCounterexample: return .temporalViolation
    case .inconclusive(_, .maximumDepth): return .maximumDepth
    case .inconclusive(_, .deadEnd): return .deadEnd
    }
}

/// The error an observer throws when a test makes one of its reports fail.
struct ObserverFailure: Error, Equatable {}

/// What a simulation run returned or threw, and what its observer was told, in order.
struct ObservedSimulation<Machine: StateMachine> {
    var result: NativeSimulationResult<Machine>?
    var failure: (any Error)?
    var reported: [SampledEnding] = []

    var ending: SampledEnding? { result.map { sampledEnding($0) } }

    /// The states of the returned trace, from the initial state on.
    var states: [Machine.Snapshot] {
        switch result {
        case .counterexample(let witness)?: return witness.trace.map { $0.state }
        case .temporalCounterexample(_, _, let trace)?: return trace.map { $0.state }
        case .inconclusive(let trace, _)?: return trace.map { $0.state }
        case nil: return []
        }
    }
}

/// Runs the simulation with an observer that records every report. The report numbered
/// `failingReport` (from one) throws `ObserverFailure` after it is recorded.
func observeSimulation<Machine: StateMachine, Generator: RandomNumberGenerator>(
    _ initial: [Machine], maximumDepth: Int, traceCount: Int, checking: ModelChecks<Machine.Property>,
    failingReport: Int? = nil, using generator: Generator
) -> ObservedSimulation<Machine> {
    var generator = generator
    var reported: [SampledEnding] = []
    var observed = ObservedSimulation<Machine>()
    do {
        observed.result = try MachineSimulator.runConfigured(initialMachines: initial, maximumDepth: maximumDepth,
            traceCount: traceCount, checking: checking, behavior: .specification, fairness: nil,
            onTrace: { result in
                reported.append(sampledEnding(result))
                if reported.count == failingReport { throw ObserverFailure() }
            }, using: &generator)
    } catch {
        observed.failure = error
    }
    observed.reported = reported
    return observed
}
