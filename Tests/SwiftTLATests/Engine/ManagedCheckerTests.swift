@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct ManagedCheckerTests {
    @Test("The plain engine and macro construct both members and take the same first step")
    func ownedInitialization() throws {
        var engine = try SwiftTLA.ClaimReview.Machine.makeMachine()
        var macro = try SwiftTLAEngineModels.ClaimReview.Machine.makeMachine()
        let start = try engine._liveState
        #expect(start.inspection.phase == .idle)
        #expect(!start.inspection.probe && !start.inspection.reached && !start.inspection.failed)
        #expect(!start.resolution.pending && !start.resolution.stopOnViolation && !start.resolution.stopOnReachability)
        #expect(try engine.formalProjection(of: engine.snapshot) == macro.formalProjection(of: macro.snapshot))
        #expect(try engine.send(.begin(excluded: false, redirected: true, violations: true, goals: false)) == [.reachability])
        #expect(try macro.send(.begin(excluded: false, redirected: true, violations: true, goals: false)) == [.reachability])
        let waiting = try engine._liveState
        #expect(waiting.inspection.phase == .reachability && waiting.inspection.probe)
        #expect(waiting.resolution.pending && waiting.resolution.stopOnViolation && !waiting.resolution.stopOnReachability)
        #expect(try engine.formalProjection(of: engine.snapshot) == macro.formalProjection(of: macro.snapshot))
        let previous = macro.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "phase == .temporal does not hold")) { try macro.send(.probed) }
        #expect(macro.snapshot == previous)
    }

    @Test("The production review requests observations in order and applies the stop rules to this candidate")
    func orderedRequests() throws {
        let root = try ClaimReviewPrefix()
        var worker = try SwiftTLA.ClaimReview.Machine.makeMachine()
        for bits in 0..<64 {
            var prefix = root
            func send(_ input: SwiftTLA.ClaimReview.Machine.Action) throws -> [SwiftTLA.ClaimReview.Machine.Output] {
                let actual = try worker.send(input)
                let (request, next) = try prefix.sending(input)
                #expect(actual == [request])
                prefix = next
                return actual
            }
            let excluded = bits & 1 != 0, redirected = bits & 2 != 0
            let stopViolation = bits & 4 != 0, stopGoal = bits & 8 != 0
            let failed = bits & 16 != 0, reached = bits & 32 != 0
            let begin = SwiftTLA.ClaimReview.Machine.Action.begin(excluded: excluded, redirected: redirected,
                violations: stopViolation, goals: stopGoal)
            #expect(try send(begin) == [.reachability])
            let waiting = worker.snapshot
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")) { try worker.step(.safety(violation: failed)) }
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")) { try worker.step(begin) }
            #expect(worker.snapshot == waiting)
            #expect(try send(.observedGoal(found: reached)) == [.invariants])
            var result = try send(.safety(violation: failed))
            if excluded || redirected {
                #expect(result == [.temporal])
                result = try send(.probed)
            }
            if failed && stopViolation { #expect(result == [.violation]) }
            else if reached && stopGoal { #expect(result == [.goal]) }
            else { #expect(result == [.keepGoing]) }
        }
    }

    @Test("Reversing worker completion preserves the canonical failure and both incoming edges")
    func completionOrder() throws {
        typealias Level = SwiftTLA.LevelCompletion.Machine
        for first in [1, 2] {
            for earlier in [1, 2] {
                for failures in 0..<4 {
                    for other in [1, 2] {
                        var level = try Level.makeMachine()
                        for source in [first, 3 - first] {
                            try level.step(.reserve(source: source, target: source == 1 ? 1 : other))
                        }
                        for source in [earlier, 3 - earlier] {
                            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "!published && returned[0] && returned[1] does not hold")) { try level.step(.publish) }
                            try level.step(.complete(source: source, violation: failures & source != 0))
                        }
                        try level.step(.publish)
                        #expect(level.state.winner == (failures == 3 ? 1 : failures))
                        #expect(level.state.edges == (failures == 0 ? (other == 1 ? 2 : 1) : 0))
                        #expect(level.state.limited == (other == 2 && failures == 0))
                        #expect(level.state.parent == (failures == 0 ? 1 : 0))
                    }
                }
            }
        }
    }

    @Test("Pinned TLC and Swift agree on every two-worker schedule", .enabled(if: pinnedTLCIsInstalled))
    func races() throws {
        typealias Level = SwiftTLAEngineModels.LevelCompletion.Machine
        let request = CheckRequest<Level>("TwoWorkers", checking: Set(Level.Property.allCases), deadlock: nil)
        let result = try compareEngineWithTLC(request, declaration: "LevelCompletion", id: "two-worker-level")
        #expect(result.initialStates == 1)
        // Each worker is unassigned, reserved or done with one of two results.
        // Equal targets remember the order of reservation. Publication adds 24 final states.
        #expect(result.states == 7 * 7 + 2 * 3 * 3 + 24)
        #expect(result.edges == 4 + 8 + 8 + 16 + 24 + 48 + 24)
        #expect(result.properties.values.filter { $0 == .reached }.count == 1)
    }
}
