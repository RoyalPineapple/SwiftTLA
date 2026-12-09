import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model of simulation control keeps its invariants in every reachable state.
struct SimulationControlModelTests {
    @Test("Every reachable control state keeps the model's invariants",
        arguments: zip([1, 1, 2, 3, 4], [1, 3, 1, 2, 4]))
    func everyReachableControlStateKeepsTheInvariants(traceCount: Int, maximumDepth: Int) throws {
        let machine = try SimulationControl.Machine.makeMachine(
            configuration: .init(traceCount: traceCount, maximumDepth: maximumDepth))
        let report = try machine.checkReport(
            properties: Set(SimulationControl.Machine.Property.allCases), checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // Every way a run ends, and every result a run returns, is reachable: the model is not vacuous.
        let states = graph.transitions.keys.map(\.state)
        #expect(Set(states.map(\.outcome)) == Set(SimulationControl.Outcome.allCases))
        let returned = Set(states.filter { $0.outcome == .returned }.map(\.result))
        #expect(returned == Set(SimulationControl.TraceResult.allCases).subtracting([.none]))
        // Every action is taken somewhere: no step of the model is dead.
        let taken = Set(graph.transitions.values.flatMap { edges in edges.map { $0.action } })
        let untaken = Set(SimulationControl.Machine.Action.allCases).subtracting(taken)
        // A run of one walk never starts another.
        #expect(untaken == (traceCount == 1 ? [.continueRun] : []))
        // A run that returns an inconclusive result ran every walk; a finding may end it sooner.
        let early = Set(states.filter { $0.outcome == .returned && $0.tracesDone < traceCount }.map(\.result))
        #expect(early.isDisjoint(with: [.maximumDepth, .deadEnd]))
        #expect(early.contains(.violation))
        print("SimulationControl: \(traceCount) traces, depth \(maximumDepth), \(graph.transitions.count) states")
    }

    /// Sends the steps to a fresh control machine for two walks of at most two steps.
    private func replay(_ steps: [SimulationControl.Action]) throws -> SimulationControl.State {
        var machine = try SimulationControl.Machine.makeMachine(configuration: .init(traceCount: 2, maximumDepth: 2))
        for step in steps { try machine.send(step) }
        return machine.state
    }

    // The sequences below are the steps the simulator sends, written out by reading
    // MachineSimulation.swift: UNCONFIRMED until the tests run.
    @Test("The steps the simulator sends for a run that returns are a behaviour of the model")
    func returningRunsAreBehaviours() throws {
        let admitted: [SimulationControl.Action] = [.admitInitial, .finishAdmission]

        let inconclusive = try replay(admitted + [.startTrace, .step, .step, .reachMaximumDepth, .finishInconclusive,
            .continueRun, .startTrace, .step, .deadEnd, .finishInconclusive, .returnResult])
        #expect(inconclusive.outcome == .returned && inconclusive.result == .deadEnd && inconclusive.tracesDone == 2)

        let initialViolation = try replay([.admitInitial, .initialViolation, .returnResult])
        #expect(initialViolation.outcome == .returned && initialViolation.result == .violation
            && initialViolation.tracesDone == 0)

        let violation = try replay(admitted + [.startTrace, .step, .successorViolation, .returnResult])
        #expect(violation.outcome == .returned && violation.result == .violation && violation.tracesDone == 1)

        let deadlock = try replay(admitted + [.startTrace, .deadlock, .returnResult])
        #expect(deadlock.outcome == .returned && deadlock.result == .deadlock && deadlock.tracesDone == 1)

        let temporal = try replay(admitted + [.startTrace, .step, .deadEnd, .temporalViolation, .returnResult])
        #expect(temporal.outcome == .returned && temporal.result == .temporalViolation && temporal.tracesDone == 1)
    }

    @Test("The steps the simulator sends for a run that throws are a behaviour of the model")
    func throwingRunsAreBehaviours() throws {
        let admitted: [SimulationControl.Action] = [.admitInitial, .finishAdmission]
        #expect(try replay([.noInitialStates]).outcome == .noInitialStates)
        #expect(try replay([.initialFailure]).outcome == .failed)
        #expect(try replay([.admitInitial, .initialFailure]).outcome == .failed)
        #expect(try replay([.initialViolation, .reportFailure]).outcome == .failed)
        #expect(try replay(admitted + [.startTrace, .walkFailure]).outcome == .failed)
        #expect(try replay(admitted + [.startTrace, .step, .walkFailure]).outcome == .failed)
        #expect(try replay(admitted + [.startTrace, .step, .step, .reachMaximumDepth, .finishFailure]).outcome == .failed)
        #expect(try replay(admitted + [.startTrace, .deadEnd, .finishInconclusive, .reportFailure]).outcome == .failed)
    }

    @Test("A step out of order is refused")
    func stepsOutOfOrderAreRefused() throws {
        let admitted: [SimulationControl.Action] = [.admitInitial, .finishAdmission]
        // A walk never takes more steps than the maximum depth.
        #expect(throws: (any Error).self) { _ = try replay(admitted + [.startTrace, .step, .step, .step]) }
        // A finding ends the run: no walk follows it.
        #expect(throws: (any Error).self) {
            _ = try replay(admitted + [.startTrace, .successorViolation, .continueRun])
        }
        // An inconclusive walk is not returned while walks remain.
        #expect(throws: (any Error).self) {
            _ = try replay(admitted + [.startTrace, .deadEnd, .finishInconclusive, .returnResult])
        }
        // No walk starts when no initial state is eligible.
        #expect(throws: (any Error).self) { _ = try replay([.finishAdmission]) }
        // Nothing follows the end of the run.
        #expect(throws: (any Error).self) { _ = try replay([.noInitialStates, .admitInitial]) }
    }
}
