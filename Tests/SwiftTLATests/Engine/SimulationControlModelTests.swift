@_spi(Checking) import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model of simulation control keeps its invariants in every reachable state.
struct SimulationControlModelTests {
    @Test("Every reachable control state keeps the model's invariants",
        arguments: zip([1, 1, 2, 3, 4], [1, 3, 1, 2, 4]))
    func everyReachableControlStateKeepsTheInvariants(traceCount: Int, maximumDepth: Int) throws {
        let machine = try SimulationControl.makeMachine(
            configuration: .init(traceCount: traceCount, maximumDepth: maximumDepth))
        let report = try machine.checkReport(
            properties: Set(SimulationControl.Property.allCases), checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        #expect(graph.temporalResults[.terminates]?.status == .satisfied)
        // Every way a run ends, and every result a run returns, is reachable: the model is not vacuous.
        let states = graph.transitions.keys
        #expect(Set(states.map(\.outcome)) == Set(SimulationControl.Outcome.allCases))
        let returned = Set(states.filter { $0.outcome == .returned }.map(\.result))
        #expect(returned == Set(SimulationControl.TraceResult.allCases).subtracting([.none]))
        // Every action is taken somewhere: no step of the model is dead.
        let taken = Set(graph.transitions.values.flatMap { edges in edges.map { $0.action } })
        let ordinary: Set<SimulationControl.Action> = [
            .admitInitial, .initialViolation, .initialFailure, .finishAdmission, .noInitialStates, .startTrace,
            .step, .successorViolation, .deadlock, .deadEnd, .reachMaximumDepth, .walkFailure,
            .finishInconclusive, .temporalViolation, .finishFailure, .reportFailure, .continueRun, .returnResult
        ]
        let observations: Set<SimulationControl.Action> = [
            .inspectAction(raw: false, violation: false, hasEligible: false),
            .inspectAction(raw: true, violation: false, hasEligible: false),
            .inspectAction(raw: true, violation: false, hasEligible: true),
            .inspectAction(raw: true, violation: true, hasEligible: false),
            .inspectAction(raw: true, violation: true, hasEligible: true)
        ]
        let untaken = ordinary.union(observations).subtracting(taken)
        // A run of one walk never starts another.
        #expect(untaken == (traceCount == 1 ? [.continueRun] : []))
        // A run that returns an inconclusive result ran every walk; a finding may end it sooner.
        let early = Set(states.filter { $0.outcome == .returned && $0.tracesDone < traceCount }.map(\.result))
        #expect(early.isDisjoint(with: [.maximumDepth, .deadEnd]))
        #expect(early.contains(.violation))
        print("SimulationControl: \(traceCount) traces, depth \(maximumDepth), \(graph.transitions.count) states")
    }

    /// Sends the steps to a fresh control machine for two walks of at most two steps.
    private let pick: SimulationControl.Action = .inspectAction(raw: true, violation: false, hasEligible: true)
    private let violationObservation: SimulationControl.Action = .inspectAction(raw: true, violation: true, hasEligible: false)

    private func replay(_ steps: [SimulationControl.Action]) throws -> SimulationControl {
        var machine = try SimulationControl.makeMachine(configuration: .init(traceCount: 2, maximumDepth: 2))
        for step in steps { try machine.send(step) }
        return machine
    }

    // The sequences below are the steps the simulator sends, written out by reading MachineSimulation.swift.
    @Test("The steps the simulator sends for a run that returns are a behaviour of the model")
    func returningRunsAreBehaviours() throws {
        let admitted: [SimulationControl.Action] = [.admitInitial, .finishAdmission]

        let inconclusive = try replay(admitted + [.startTrace, pick, .step, pick, .step, .reachMaximumDepth, .finishInconclusive,
            .continueRun, .startTrace, pick, .step, .deadEnd, .finishInconclusive, .returnResult])
        #expect(inconclusive.outcome == .returned && inconclusive.result == .deadEnd && inconclusive.tracesDone == 2)

        let initialViolation = try replay([.admitInitial, .initialViolation, .returnResult])
        #expect(initialViolation.outcome == .returned && initialViolation.result == .violation
            && initialViolation.tracesDone == 0)

        let violation = try replay(admitted + [.startTrace, pick, .step, violationObservation, .successorViolation, .returnResult])
        #expect(violation.outcome == .returned && violation.result == .violation && violation.tracesDone == 1)

        let deadlock = try replay(admitted + [.startTrace, .deadlock, .returnResult])
        #expect(deadlock.outcome == .returned && deadlock.result == .deadlock && deadlock.tracesDone == 1)

        let temporal = try replay(admitted + [.startTrace, pick, .step, .deadEnd, .temporalViolation, .returnResult])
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
        #expect(try replay(admitted + [.startTrace, pick, .step, .walkFailure]).outcome == .failed)
        #expect(try replay(admitted + [.startTrace, pick, .step, pick, .step, .reachMaximumDepth, .finishFailure]).outcome == .failed)
        #expect(try replay(admitted + [.startTrace, .deadEnd, .finishInconclusive, .reportFailure]).outcome == .failed)
    }

    private func expectRefusal(of action: SimulationControl.Action, after prefix: [SimulationControl.Action]) throws {
        var machine = try SimulationControl.makeMachine(configuration: .init(traceCount: 2, maximumDepth: 2))
        for step in prefix { try machine.send(step) }
        let before = machine.snapshot
        #expect { try machine.send(action) } throws: { error in
            if case GeneratedMachineError.noMatchingSuccessor = error { return true }
            return false
        }
        #expect(machine.snapshot == before)
    }

    @Test("A step out of order is refused")
    func stepsOutOfOrderAreRefused() throws {
        let admitted: [SimulationControl.Action] = [.admitInitial, .finishAdmission]
        // A walk never takes more steps than the maximum depth.
        try expectRefusal(of: pick, after: admitted + [.startTrace, pick, .step, pick, .step])
        // A finding ends the run: no walk follows it.
        try expectRefusal(of: .continueRun, after: admitted + [.startTrace, violationObservation, .successorViolation])
        // An inconclusive walk is not returned while walks remain.
        try expectRefusal(of: .returnResult, after: admitted + [.startTrace, .deadEnd, .finishInconclusive])
        // No walk starts when no initial state is eligible.
        try expectRefusal(of: .finishAdmission, after: [])
        // Nothing follows the end of the run.
        try expectRefusal(of: .admitInitial, after: [.noInitialStates])
    }

    @Test("The first decisive randomized observation ends the scan and raw violations have priority")
    func inspectionSelectsFirstDecisiveAction() throws {
        let start: [SimulationControl.Action] = [.admitInitial, .finishAdmission, .startTrace]
        #expect(SimulationControl.inspect(violation: true, eligible: true) == .violation)
        #expect(SimulationControl.inspect(violation: false, eligible: true) == .selected)
        #expect(SimulationControl.inspect(violation: false, eligible: false) == .searching)
        #expect(SimulationControl.inspect(violation: true, eligible: false) == .violation)
        let rejected = try replay(start + [.inspectAction(raw: true, violation: false, hasEligible: false), .inspectAction(raw: false, violation: false, hasEligible: false)])
        #expect(rejected.rawSuccessorSeen)
        try expectRefusal(of: .deadlock, after: start + [.inspectAction(raw: true, violation: false, hasEligible: false)])
        try expectRefusal(of: violationObservation, after: start + [pick])
        try expectRefusal(of: .inspectAction(raw: false, violation: true, hasEligible: false), after: start)
        let decisive = try replay(start + [.inspectAction(raw: true, violation: true, hasEligible: true)])
        #expect(decisive.inspection == .violation)
        try expectRefusal(of: pick, after: start + [violationObservation])
        try expectRefusal(of: .deadEnd, after: start + [pick])
        try expectRefusal(of: .step, after: start)
        let stepped = try replay(start + [.inspectAction(raw: true, violation: false, hasEligible: false), pick, .step])
        #expect(stepped.depth == 1 && !stepped.rawSuccessorSeen)
    }

    @Test("Random ranks select the corresponding candidate, including the first and last")
    func picksRespectTheSuppliedDraw() {
        for count in 0...12 {
            for rank in -1...count {
                let expected = Array(0..<count).indices.contains(rank) ? rank : -1
                #expect(SimulationControl.sampleIndex(count: count, rank: rank) == expected)
            }
        }
        for check in [false, true] {
            for stopped in [false, true] {
                #expect(SimulationControl.exhausted(checkDeadlock: check, stopped: stopped)
                    == (check && stopped ? .deadlock : .deadEnd))
            }
        }
    }


    @Test("The inspection claims detect impossible selections and false stop reasons")
    func rejectsCorruptedInspectionState() throws {
        let start: [SimulationControl.Action] = [.admitInitial, .finishAdmission, .startTrace]
        let lostRaw = try replay(start + [.inspectAction(raw: true, violation: false, hasEligible: false),
        .inspectAction(raw: false, violation: false, hasEligible: false)])
        let forgotten = lostRaw.replacing(rawSuccessorSeen: false)
        #expect(try forgotten.violatedInvariants(checking: [.rawObservationPersistsUntilStep], atLevel: 1)
            == [.rawObservationPersistsUntilStep])

        let selected = try replay(start + [pick])
        let nonexistentSuccessor = selected.replacing(rawSuccessorSeen: false)
        #expect(try nonexistentSuccessor.violatedInvariants(checking: [.selectedActionHasRawSuccessor], atLevel: 1)
            == [.selectedActionHasRawSuccessor])

        let finding = try replay(start + [violationObservation, .successorViolation])
        let unseenViolation = finding.replacing(inspection: .searching)
        #expect(try unseenViolation.violatedInvariants(checking: [.successorFindingCameFromInspection], atLevel: 1)
            == [.successorFindingCameFromInspection])

        let stopped = try replay(start + [.deadlock])
        let falseDeadlock = stopped.replacing(rawSuccessorSeen: true)
        #expect(try falseDeadlock.violatedInvariants(checking: [.deadlockHasNoRawSuccessor], atLevel: 1)
            == [.deadlockHasNoRawSuccessor])
    }

}

private extension SimulationControl {
    func replacing(inspection inspectionValue: Inspection? = nil,
        rawSuccessorSeen rawSuccessorSeenValue: Bool? = nil) -> Self {
        Self(traceCount: traceCount, maximumDepth: maximumDepth, phase: phase, outcome: outcome, result: result,
            eligible: eligible, tracesDone: tracesDone, depth: depth, inspection: inspectionValue ?? inspection,
            rawSuccessorSeen: rawSuccessorSeenValue ?? rawSuccessorSeen,
            observedRawSinceLastStep: observedRawSinceLastStep)
    }
}
