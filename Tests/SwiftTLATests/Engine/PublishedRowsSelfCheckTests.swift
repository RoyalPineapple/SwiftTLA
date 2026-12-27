import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing
import UpstreamParity

struct PublishedRowsSelfCheckTests {
    private typealias Machine = PublishedRowsSelfCheck.Machine

    private func request(_ forge: Bool, _ lie: Bool) -> CheckRequest<Machine> {
        CheckRequest<Machine>("rows", configuration: .init(forge: forge, lie: lie),
                              checking: Set(Machine.Property.allCases), deadlock: nil)
    }

    @Test("The graph alone accepts a forged endpoint only with a lying confirmation",
          arguments: [false, true], [false, true])
    func independentlyCommitted(forge: Bool, lie: Bool) throws {
        let start = try Machine.makeMachine(configuration: .init(forge: forge, lie: lie))
        let local: Set<Machine.Property> = [.expectedProtocol, .checker(.confirmationMatchesGraph)]
        let report = try start.checkReport(properties: local, checkDeadlock: false, maximumStates: 32)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Incomplete replay script\n\(report)")
            return
        }
        try #require(graph.stateCount == (forge ? 20 : 19) && graph.safetyViolations.isEmpty)
        for claim in local {
            try #require(report.propertyResults[claim]?.observed == .satisfied)
        }
        // A stop at storage corruption must not mask a later false publication.
        let controls: [(Machine.Property, Bool)] = [(.storedAsAdmitted, forge), (.noPublishedLie, forge && lie)]
        for (claim, fails) in controls {
            let single = try start.checkReport(properties: [claim], checkDeadlock: false, maximumStates: 32)
            try #require(single.propertyResults[claim]?.observed == (fails ? .violated : .satisfied))
        }
        var cursor = start
        for _ in 0..<16 { try cursor.step(.advance) }
        let pending = try cursor._systemModel()
        try #require(pending.committed == [2] && pending.roots == [1, 2] && pending.ends == [0, 1, 1])
        try #require(pending.checker.graph.count == 0 && pending.checker.pendingClaim == 0)
        try cursor.step(.advance)
        let handed = try cursor._systemModel()
        try #require(handed.checker.graph.targets == [forge ? 1 : 2] && handed.checker.pendingClaim == 1)
        try cursor.step(.advance)
        let proposed = try cursor._systemModel()
        try #require(proposed.confirmation == forge && proposed.rejected == !forge)
        if forge { try cursor.step(.advance) }
        let final = try cursor._systemModel()
        try #require(final.rejected == !(forge && lie) && final.verdict == (forge && lie))
        try #require(!final.checker.replay.replaying && final.checker.temporalBrokeAny == final.verdict)
        // The rejected model still offers both late answers to the Checker.
        try #require(try cursor.successors().isEmpty)
    }

    @Test("Pinned TLC sees storage corruption at publication and the false trace only after the lying answer",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true], [false, true])
    func externalPublication(forge: Bool, lie: Bool) throws {
        let imports = ["EngineGraphs", "AdmissionRules", "FreezeRules", "ExplorationControl", "ClaimInspection", "ClaimResolution",
                       "ClaimReview", "ArrivalReview", "Explore", "PathSearch", "Replay", "Checker"]
        let subject = "SelfChecks/PublishedRowsSelfCheck"
        let id = "published-rows-\(forge)-\(lie)"
        let scenario = request(forge, lie)
        let spec = try checkedScenario(scenario, in: "../../Sources/EngineModels/\(subject).swift",
                                       importing: imports.map { "../../Sources/EngineModels/\($0).swift" }, captureFailures: false)
        let controls = spec.checkNames.subtracting(["storedAsAdmitted", "noPublishedLie"])
        try #require(controls.contains("expectedProtocol") && controls.contains("checker_confirmationMatchesGraph"))
        let (count, _) = try pinnedTLCDistinctStates(spec, id: id, checking: controls)
        // The true row fails the slot check in judged. The forged row additionally
        // asks for a physical confirmation, whether or not its caller will lie.
        #expect(count == (forge ? 20 : 19))
        for name in ["storedAsAdmitted", "noPublishedLie"] {
            try #require(spec.checkNames.contains(name))
            let bundle = try spec.tlaBundle(checking: [name], checkDeadlock: false)
            let (outcome, log) = try pinnedTLCRun(bundle: bundle, id: "\(id)-\(name)")
            if forge && (name == "storedAsAdmitted" || lie) {
                try #require(outcome == .safetyViolation, "\(log)")
                try #require(log.contains("Invariant \(name) is violated"), "\(log)")
                try #require(log.contains(name == "storedAsAdmitted" ? "turn = 17" : "turn = 19"))
            } else {
                try #require(outcome == .completed, "\(log)")
            }
        }
    }
}
