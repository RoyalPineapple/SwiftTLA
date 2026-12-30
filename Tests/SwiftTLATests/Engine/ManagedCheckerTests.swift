@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct ManagedCheckerTests {
    @Test("The plain engine and macro construct their inspector and take the same first step")
    func ownedInitialization() throws {
        var engine = try _CheckedSubject<SwiftTLA.ClaimReview>(configuredWith: .init())
        var macro = try _CheckedSubject<SwiftTLAEngineModels.ClaimReview>(configuredWith: .init())
        let start = try engine._liveState
        #expect(start.inspection.phase == .idle)
        #expect(!start.inspection.probe && !start.inspection.reached && !start.inspection.failed)
        #expect(!start.stopOnViolation && !start.stopOnReachability)
        #expect(try engine.formalProjection(of: engine.snapshot) == macro.formalProjection(of: macro.snapshot))
        #expect(try engine.send(.begin(excluded: false, redirected: true, violations: true, goals: false)) == [.reachability])
        #expect(try macro.send(.begin(excluded: false, redirected: true, violations: true, goals: false)) == [.reachability])
        let waiting = try engine._liveState
        #expect(waiting.inspection.phase == .reachability && waiting.inspection.probe)
        #expect(waiting.stopOnViolation && !waiting.stopOnReachability)
        #expect(try engine.formalProjection(of: engine.snapshot) == macro.formalProjection(of: macro.snapshot))
        let previous = macro.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "phase == .temporal does not hold")) { try macro.send(.probed(violation: false)) }
        #expect(macro.snapshot == previous)
    }

    @Test("The production review requests observations in order and applies the stop rules to this candidate")
    func orderedRequests() throws {
        var worker = try _CheckedSubject<SwiftTLA.ClaimReview>(configuredWith: .init())
        let refused = GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")
        for bits in 0..<64 {
            func send(_ input: _CheckedSubject<SwiftTLA.ClaimReview>.Action) throws -> [_CheckedSubject<SwiftTLA.ClaimReview>.Output] {
                try worker.send(input)
            }
            let excluded = bits & 1 != 0, redirected = bits & 2 != 0
            let stopViolation = bits & 4 != 0, stopGoal = bits & 8 != 0
            let failed = bits & 16 != 0, reached = bits & 32 != 0
            let begin = _CheckedSubject<SwiftTLA.ClaimReview>.Action.begin(excluded: excluded, redirected: redirected,
                violations: stopViolation, goals: stopGoal)
            #expect(try send(begin) == [.reachability])
            let waiting = worker.snapshot
            #expect(throws: refused) { try worker.step(.safety(violation: failed)) }
            #expect(throws: refused) {
                try worker.step(.begin(excluded: !excluded, redirected: !redirected, violations: !stopViolation, goals: !stopGoal))
            }
            #expect(worker.snapshot == waiting)
            let policy = try worker._liveState
            #expect(policy.stopOnViolation == stopViolation && policy.stopOnReachability == stopGoal)
            #expect(try send(.observedGoal(found: reached)) == [.invariants])
            var result = try send(.safety(violation: failed))
            if excluded || redirected {
                #expect(result == [.temporal])
                result = try send(.probed(violation: false))
            }
            if failed && stopViolation { #expect(result == [.violation]) }
            else if reached && stopGoal { #expect(result == [.goal]) }
            else { #expect(result == [.keepGoing]) }
            let finished = worker.snapshot
            #expect(try worker._liveState.inspection.phase == .idle)
            #expect(throws: refused) { try worker.step(.probed(violation: false)) }
            #expect(throws: refused) { try worker.step(.observedGoal(found: reached)) }
            #expect(throws: refused) { try worker.step(.safety(violation: failed)) }
            #expect(worker.snapshot == finished)
        }
    }
}
