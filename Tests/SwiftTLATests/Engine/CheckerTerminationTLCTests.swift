import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing
import UpstreamParity

@Suite(.serialized, .enabled(if: pinnedTLCIsInstalled))
struct CheckerTerminationTLCTests {
    private typealias Machine = _CheckedSubject<CheckerSelfCheck>
    static let imports = [
        "EngineGraphs", "AdmissionRules", "FreezeRules", "ExplorationControl", "ClaimInspection",
        "ClaimReview", "ArrivalReview", "Explore", "PathSearch", "Replay",
        "TemporalClaims", "TarjanSplitter", "GroupJudge", "FairLoopSearch", "FairCycleSearch",
        "LassoSearch", "TemporalJudge", "Checker"
    ]
    static let subject = "SelfChecks/CheckerSelfCheck"

    @Test("The whole Checker agrees with TLC on the graph and its answer after replay")
    func fair() throws {
        let scenario = CheckRequest<Machine>("wholeChecker", configuration: .init(
            size: 2, edges: 2, initial: 1, bad: 0, goal: 0, deadlock: true, budget: 2, withholdConfirmation: false),
            checking: Set(Machine.claimSwiftNames.keys), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: Self.subject, id: "whole-checker", importing: Self.imports,
                                   captureFailures: false)
    }

    @Test("TLC distinguishes an unfair caller from a withheld confirmation", arguments: [false, true])
    func control(stalled: Bool) throws {
        let configuration = stalled
            ? CheckerSelfCheck.Configuration(size: 2, edges: 2, initial: 1, bad: 0, goal: 0, deadlock: true,
                                             budget: 2, withholdConfirmation: true)
            : CheckerSelfCheck.Configuration(size: 1, edges: 0, initial: 1, bad: 0, goal: 0, deadlock: false,
                                             budget: 1, withholdConfirmation: false)
        let scenario = CheckRequest<Machine>("progress", configuration: configuration,
                                              checking: Set(Machine.claimSwiftNames.keys), deadlock: nil,
                                              behavior: stalled ? .specification : .initialAndNext)
        let spec = try checkedScenario(scenario, in: "../../Sources/EngineModels/\(Self.subject).swift",
                                      importing: Self.imports.map { "../../Sources/EngineModels/\($0).swift" }, captureFailures: false)
        let exploration = "checker_explore_exploration_terminates"
        try #require(spec.temporalNames == ["answers", exploration, "checker_judge_loops_finishes", "checker_judge_lassos_answers"])
        for claim in ["answers", exploration] {
            let bundle = try spec.tlaBundle(checking: [claim], checkDeadlock: false)
            let (outcome, log) = try pinnedTLCRun(bundle: bundle, id: "whole-checker-\(stalled)-\(claim)")
            let succeeds = stalled && claim == exploration
            try #require(outcome == (succeeds ? .completed : .livenessViolation), "\(log)")
            print("Checker control stalled=\(stalled), \(claim) \(outcome)")
        }
    }
}
