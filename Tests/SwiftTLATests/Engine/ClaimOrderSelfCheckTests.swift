import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing
import UpstreamParity

struct ClaimOrderSelfCheckTests {
    private typealias Machine = ClaimOrderSelfCheck.Interleaving

    @Test("The caller supplies both answers or withholds the first judgment or confirmation",
          arguments: [false, true], [false, true])
    func check(parallelMoves: Bool, withholdFirst: Bool) throws {
        let configuration = ClaimOrderSelfCheck.Configuration(parallelMoves: parallelMoves, withholdFirst: withholdFirst)
        let machine = try Machine.makeMachine(configuration: configuration)
        let report = try machine.checkReport(properties: Set(Machine.Property.allCases), checkDeadlock: false, maximumStates: 32)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Incomplete claim check\n\(report)")
            return
        }
        let last = withholdFirst ? (parallelMoves ? 14 : 9) : (parallelMoves ? 17 : 11)
        try #require(graph.stateCount == last + 1)

        // The script spends one turn waiting for the writer. No findings or claims
        // cross that boundary until the caller supplies the rows.
        var handoff = machine
        for _ in 0..<(parallelMoves ? 12 : 8) { try handoff.step(.advance) }
        let pending = try handoff._systemModel()
        try #require(pending.publications == pending.turn && pending.checker.graph.count == 0)
        try #require(!pending.checker.searchedAll && pending.checker.claim == 0)
        try #require(pending.slots == (parallelMoves ? [1, 1] : []))
        try handoff.step(.advance)
        let published = try handoff._systemModel()
        try #require(published.checker.graph == pending.offered && published.checker.claim == 1)
        try #require(published.checker.searchedAll && published.publications == pending.publications + 3)
        try #require(graph.safetyViolations.isEmpty)
        for claim in Machine.invariantProperties {
            try #require(report.propertyResults[claim]?.observed == .satisfied, "\(claim)\n\(report)")
        }
        let exploration = Machine.Property.checker(.explore(.exploration(.terminates)))
        let childClaims: Set<Machine.Property> = [exploration, .checker(.judge(.loops(.finishes))),
                                                    .checker(.judge(.lassos(.answers)))]
        try #require(Set(graph.temporalResults.keys) == childClaims.union([.finished]))
        for claim in childClaims { try #require(graph.temporalResults[claim]?.status == .satisfied) }
        let completion = try #require(graph.temporalResults[.finished])
        try #require(completion.status == (withholdFirst ? .violated : .satisfied), "\(report)")
        if withholdFirst {
            let witness = try #require(completion.witness)
            var waiting = try Machine.makeMachine(configuration: configuration)
            try #require(completion.reason == .violatingFairLasso)
            try #require(witness.prefixActions.count == last)
            try #require(!witness.cycleActions.isEmpty)
            try #require(witness.cycleActions.allSatisfy { $0 == nil })
            try #require(witness.cycle.first == witness.cycle.last)
            for (states, actions) in [(witness.prefix, witness.prefixActions), (witness.cycle, witness.cycleActions)] {
                try #require(states.count == actions.count + 1)
                try #require(states.first == waiting.snapshot)
                for (action, state) in zip(actions, states.dropFirst()) {
                    if let action { try waiting.step(action) }
                    try #require(waiting.snapshot == state)
                }
            }
            let model = try waiting._systemModel()
            try #require(model.turn == last && !model.unexpected)
            try #require(model.checker.explore.exploration.phase == .done && model.checker.searchedAll)
            if parallelMoves {
                #expect(model.publications == 16 && model.checker.claim == -1)
                #expect(model.checker.replay.replaying && model.checker.replay.step == 0)
                #expect(model.checker.replay.trace == SwiftTLAEngineModels.Trace(path: [1], loop: [1], edges: [1]))
                #expect(model.checker.temporalStatus == .satisfied)
            } else {
                #expect(model.publications == 11 && model.checker.claim == 1 && model.checker.temporalStatus == .satisfied)
            }
            #expect(try waiting.successors().isEmpty)
        } else {
            var answered = try Machine.makeMachine(configuration: configuration)
            for _ in 0..<last {
                try answered.step(.advance)
                let model = try answered._systemModel()
                if parallelMoves && (model.turn == 14 || model.turn == 16) {
                    let claim = model.turn == 14 ? 1 : 2
                    let replay = model.checker.replay
                    try #require(replay.replaying && replay.step == 0 && model.checker.claim == -claim)
                    try #require(replay.trace == SwiftTLAEngineModels.Trace(path: [1], loop: [1], edges: [claim]))
                    let graph = model.checker.graph
                    try #require(graph.initial == [1] && graph.offsets == [0, 2] && graph.targets == [1, 1])
                }
            }
            let model = try answered._systemModel()
            #expect(model.turn == last && model.publications == (parallelMoves ? 21 : 15) && !model.unexpected)
            #expect(model.checker.temporalTrace == SwiftTLAEngineModels.Trace(path: [1], loop: [1], edges: [parallelMoves ? 1 : 0]))
            #expect(try answered.successors().isEmpty)
        }
    }

    @Test("TLC agrees on both answers and on the unanswered judgment or confirmation",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func exportedClaims(parallelMoves: Bool) throws {
        let imports = CheckerTerminationTLCTests.imports
        let subject = "SelfChecks/ClaimOrderSelfCheck"
        let id = parallelMoves ? "claim-confirmation" : "claim-order"
        let responsive = CheckRequest<Machine>("responsive", configuration: .init(parallelMoves: parallelMoves, withholdFirst: false),
                                               checking: Set(Machine.claimSwiftNames.keys), deadlock: nil)
        let report = try compareEngineWithTLC(responsive, declaration: subject, id: id, importing: imports, captureFailures: false)
        #expect(report.states == (parallelMoves ? 18 : 12))

        // The comparison helper requires all selected claims to hold. Check the expected failure independently.
        let stalled = CheckRequest<Machine>("stalled", configuration: .init(parallelMoves: parallelMoves, withholdFirst: true),
                                            checking: Set(Machine.claimSwiftNames.keys), deadlock: nil)
        let spec = try checkedScenario(stalled, in: "../../Sources/EngineModels/\(subject).swift",
                                       importing: imports.map { "../../Sources/EngineModels/\($0).swift" }, captureFailures: false)
        let exploration = "checker_explore_exploration_terminates"
        try #require(spec.temporalNames == ["finished", exploration, "checker_judge_loops_finishes", "checker_judge_lassos_answers"])
        let safety = spec.checkNames.subtracting(spec.temporalNames)
        let (count, _) = try pinnedTLCDistinctStates(spec, id: "\(id)-wait", checking: safety.union([exploration]))
        #expect(count == (parallelMoves ? 15 : 10))
        let bundle = try spec.tlaBundle(checking: ["finished"], checkDeadlock: false)
        let (outcome, log) = try pinnedTLCRun(bundle: bundle, id: "\(id)-stall")
        try #require(outcome == .livenessViolation, "\(log)")
        if parallelMoves {
            // The final concrete state precedes the closing stutter in the pinned TLC trace.
            let last = try #require(log.components(separatedBy: "State 15:").last)
            try #require(last.contains("State 16: Stuttering"), "\(last)")
            try #require(last.contains("turn = 14") && last.contains("publications = 16"))
            try #require(last.contains("claim |-> -1"))
            try #require(last.contains("replaying |-> TRUE") && last.contains("edges |-> <<1>>"))
        }
    }
}
