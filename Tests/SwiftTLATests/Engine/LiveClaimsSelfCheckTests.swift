import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing
import UpstreamParity

@Suite(.serialized)
struct LiveClaimsSelfCheckTests {
    private typealias Machine = LiveClaimsSelfCheck.Machine

    @Test("The real judge supplies both answers and the checker waits for replay of the second claim",
          arguments: [false, true])
    func liveAnswers(withholdConfirmation: Bool) throws {
        let start = try Machine.makeMachine(configuration: .init(withholdConfirmation: withholdConfirmation))
        let report = try start.checkReport(properties: Set(Machine.Property.allCases), checkDeadlock: false, maximumStates: 5_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Incomplete live two-claim check\n\(report)")
            return
        }
        try #require(graph.safetyViolations.isEmpty, "\(report)")
        for claim in Machine.invariantProperties {
            try #require(report.propertyResults[claim]?.observed == .satisfied, "\(claim)\n\(report)")
        }
        let exploration = Machine.Property.checker(.explore(.exploration(.terminates)))
        let expected: Set<Machine.Property> = [.answeredBoth, exploration, .judge(.loops(.finishes)), .judge(.lassos(.answers))]
        try #require(Set(graph.temporalResults.keys) == expected)
        for claim in expected.subtracting([.answeredBoth]) {
            try #require(graph.temporalResults[claim]?.status == .satisfied, "\(claim)\n\(report)")
        }
        let result = try #require(graph.temporalResults[.answeredBoth])
        try #require(result.status == (withholdConfirmation ? .violated : .satisfied), "\(report)")

        // The script and both searches have a unique next turn until the requested confirmation.
        var machine = start
        let expectedTrace = SwiftTLAEngineModels.Trace(path: [1], loop: [1], edges: [1])
        for _ in 1..<graph.stateCount {
            let moves = try machine.successors()
            try #require(moves.count == 1)
            machine = moves[0].machine
            let current = try machine._systemModel()
            if current.turn == 10 {
                try #require(current.publications == 10 && current.slots == [1])
                try #require(!current.checker.searchedAll && current.checker.graph.count == 0 && current.claim == 0)
            } else if current.turn == 11 {
                try #require(current.publications == 13 && current.claim == 1)
                try #require(current.checker.searchedAll && current.checker.graph == current.offered)
            }
        }
        let model = try machine._systemModel()
        try #require(model.checker.searchedAll && model.checker.explore.exploration.phase == .done && !model.fault)
        try #require(model.trace == expectedTrace && model.claim == 2 && model.waiting && model.answered)
        try #require(try machine.successors().isEmpty)
        if withholdConfirmation {
            try #require(model.turn == 17 && model.delivered == 1 && model.publications == 16)
            try #require(model.checker.temporalBroken == 2 && !model.confirmed && !model.reported)
            try #require(model.checker.replay.replaying && model.checker.replay.trace == expectedTrace)
            let witness = try #require(result.witness)
            try #require(result.reason == .violatingFairLasso)
            try #require(!witness.cycleActions.isEmpty && witness.cycleActions.allSatisfy { $0 == nil })
            var replay = start
            for (states, actions) in [(witness.prefix, witness.prefixActions), (witness.cycle, witness.cycleActions)] {
                try #require(states.count == actions.count + 1 && states.first == replay.snapshot)
                for (action, state) in zip(actions, states.dropFirst()) {
                    if let action { try replay.step(action) }
                    try #require(replay.snapshot == state)
                }
            }
            #expect(replay.snapshot == machine.snapshot)
        } else {
            try #require(model.turn == 18 && model.delivered == 2 && model.publications == 18)
            try #require(model.confirmed && model.reported && model.checker.temporalTrace == expectedTrace)
            #expect(model.checker.pendingClaim == 0 && model.checker.temporalBroken == 0)
        }
    }

    @Test("TLC confirms both published answers and detects a missing physical confirmation",
          .enabled(if: pinnedTLCIsInstalled))
    func exportedAnswers() throws {
        let imports = ["EngineGraphs", "AdmissionRules", "FreezeRules", "ExplorationControl", "ClaimInspection", "ClaimResolution",
                       "ClaimReview", "ArrivalReview", "Explore", "PathSearch", "Replay", "Checker",
                       "TemporalClaims", "TarjanSplitter", "GroupJudge",
                       "FairLoopSearch", "FairCycleSearch", "LassoSearch", "TemporalJudge"]
        let subject = "SelfChecks/LiveClaimsSelfCheck"
        let responsive = CheckRequest<Machine>("live", configuration: .init(withholdConfirmation: false),
                                               checking: Set(Machine.Property.allCases), deadlock: nil)
        let report = try compareEngineWithTLC(responsive, declaration: subject, id: "live-claims",
                                              maximumStates: 5_000, importing: imports, captureFailures: false)
        let stalled = CheckRequest<Machine>("withheld", configuration: .init(withholdConfirmation: true),
                                            checking: Set(Machine.Property.allCases), deadlock: nil)
        let spec = try checkedScenario(stalled, in: "../../Sources/EngineModels/\(subject).swift",
            importing: imports.map { "../../Sources/EngineModels/\($0).swift" }, captureFailures: false)
        try #require(spec.temporalNames == ["answeredBoth", "checker_explore_exploration_terminates",
                                            "judge_loops_finishes", "judge_lassos_answers"])
        let (count, _) = try pinnedTLCDistinctStates(spec, id: "live-claims-wait",
            checking: spec.checkNames.subtracting(["answeredBoth"]))
        // The positive run takes exactly one additional step, confirming the pending edge.
        try #require(count + 1 == report.states)
        let bundle = try spec.tlaBundle(checking: ["answeredBoth"], checkDeadlock: false)
        let (outcome, log) = try pinnedTLCRun(bundle: bundle, id: "live-claims-stall")
        try #require(outcome == .livenessViolation, "\(log)")
        let states = log.components(separatedBy: "State \(count):")
        try #require(states.count == 2, "\(log)")
        let last = try #require(states.last)
        try #require(last.contains("State \(count + 1): Stuttering"), "\(last)")
        try #require(last.contains("turn = 17") && last.contains("publications = 16"))
        try #require(last.contains("pendingClaim |-> 0") && last.contains("temporalBroken |-> 2"))
        try #require(last.contains("replaying |-> TRUE") && last.contains("edges |-> <<1>>"))
    }
}
