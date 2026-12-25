@_spi(Checking) @testable import SwiftTLA
import Testing

struct ReplayControlModelTests {
    private typealias Replay = ReplayControl

    @Test("Every possible observation sequence maintains its claims and reaches a verdict", arguments: [0, 1, 2, 3])
    func allReplayObservationsTerminate(count: Int) throws {
        let config = Replay.Configuration(traceCount: count)
        let report = try CheckRequest<Replay.Machine>("replay", configuration: config,
            checking: Set(Replay.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 20_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("Replay verification failed: \(report)"); return }
        #expect(graph.temporalResults[.terminates]?.status == .satisfied)
        let verdicts = Set(graph.transitions.keys.map(\.state.verdict))
        if count == 0 {
            #expect(verdicts == [.pending, .malformed])
        } else {
            #expect(verdicts.contains(.succeeded))
            #expect(verdicts.contains(.branchMismatch) == (count > 1))
            #expect(verdicts.contains(.dispatchFailure) == (count > 1))
            #expect(verdicts.isSuperset(of: [.malformed, .configurationMismatch, .snapshotMismatch]))
        }
    }

    @Test("Replay admits dispatch only after shape and branch validation and stops at the first mismatch")
    func rejectsTheFirstFailedObservation() throws {
        for failureStep in 0..<3 {
            for failure in [Replay.Verdict.malformed, .branchMismatch, .dispatchFailure, .configurationMismatch, .snapshotMismatch] {
                if (failure == .branchMismatch || failure == .dispatchFailure) && failureStep == 0 { continue }
                var model = try Replay.Machine.makeMachine(configuration: .init(traceCount: 3))
                for step in 0...failureStep {
                    let malformed = step == failureStep && failure == .malformed
                    try model.step(.answerShape(hasAction: malformed ? step == 0 : step != 0))
                    if malformed { break }
                    if step > 0 {
                        let mismatch = step == failureStep && failure == .branchMismatch
                        try model.step(.answerBranch(hasEvidence: true, matchesArm: !mismatch))
                        if mismatch { break }
                        let dispatchFailed = step == failureStep && failure == .dispatchFailure
                        try model.step(.answerDispatch(succeeded: !dispatchFailed))
                        if dispatchFailed { break }
                    }
                    let configuration = step == failureStep && failure == .configurationMismatch
                    try model.step(.answerConfiguration(matches: !configuration))
                    if configuration { break }
                    try model.step(.answerSnapshot(matches: step != failureStep || failure != .snapshotMismatch))
                }
                #expect(model.state.verdict == failure)
                #expect(model.state.step == failureStep)
                #expect(model.state.phase == .done)
                #expect(try model.violatedInvariants(atLevel: 1).isEmpty)
            }
        }
    }

    @Test("A claimed replay success after an incomplete prefix violates the model")
    func detectsUnmatchedSuccess() throws {
        let config = Replay.Configuration(traceCount: 2)
        var model = try Replay.Machine.makeMachine(configuration: config)
        try model.step(.answerShape(hasAction: false))
        try model.step(.answerConfiguration(matches: true))
        try model.step(.answerSnapshot(matches: true))
        var state = model.state
        state.phase = .done
        state.verdict = .succeeded
        let premature = Replay.Machine._machineForRefinement(state, configuration: config)
        #expect(try premature.violatedInvariants(checking: [.successMatchesWholeTrace], atLevel: 1) == [.successMatchesWholeTrace])
    }


    @Test("A replay cannot skip configuration approval or report a mismatch unsupported by the observation")
    func detectsSkippedAndInventedReplayChecks() throws {
        let config = Replay.Configuration(traceCount: 1)
        var model = try Replay.Machine.makeMachine(configuration: config)
        try model.step(.answerShape(hasAction: false))
        try model.step(.answerConfiguration(matches: true))
        var skipped = model.state
        skipped.configurationsAccepted = 0
        let unchecked = Replay.Machine._machineForRefinement(skipped, configuration: config)
        #expect(try unchecked.violatedInvariants(checking: [.acceptedChecksFollowTraceOrder], atLevel: 1)
            == [.acceptedChecksFollowTraceOrder])

        try model.step(.answerSnapshot(matches: false))
        var invented = model.state
        invented.observedSnapshot = true
        let contradicted = Replay.Machine._machineForRefinement(invented, configuration: config)
        #expect(try contradicted.violatedInvariants(checking: [.failureReasonsMatchObservations], atLevel: 1)
            == [.failureReasonsMatchObservations])
    }

}
