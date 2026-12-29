import PortTestScope
import PortRegistry
import SwiftTLA
import UpstreamParity
import Testing
import UpstreamPorts

@Suite(PublishedPortsScope())
struct PublishedAssumptionClauseTests {
    @Test("Token ring requires positive N and M and N at most M + 1")
    func tokenRingConfiguration() throws {
        let invalid = CheckRequest<TokenRingModel>("TooFewValues",
            configuration: .init(nodeCount: 4, counterModulus: 2), checking: [.TypeOK], deadlock: nil)
        #expect(throws: ExplorationError.assumptionViolated) {
            try invalid.explore(maximumStates: 16)
        }
        let rendered = try renderCorpusValidation(TokenRingChecks.sixNodes.request).tlaBundle
        let lines = Set(rendered.tla.split(separator: "\n").map(String.init))
        let assumed: Set<String> = lines.filter { $0.hasPrefix("ASSUME ") }
        #expect(assumed == ["ASSUME positiveNodeCount", "ASSUME positiveModulus", "ASSUME sufficientValues"])
        // The comparison reports a range that traps as a failed start instead of assuming it away.
        #expect(lines.contains { $0.hasPrefix("__SwiftTLAAnyInitialEvaluationFailure ==") && $0.contains("0 <= N /\\ 0 <= M") })
        for (name, predicate) in [("positiveNodeCount", "N > 0"), ("positiveModulus", "M > 0"), ("sufficientValues", "N <= M + 1")] {
            #expect(lines.contains("ASSUME \(name)"))
            #expect(lines.contains("\(name) == \(predicate)"))
        }
        let start = try TokenRingModel.makeMachine(
            .init(nodeCount: 6, counterModulus: 6, counters: TotalMap(keys: 0..<6, repeating: 0)),
            configuration: .init(nodeCount: 6, counterModulus: 6))
        #expect(try start.assumptionsHold())
        // M = 1 gives exactly one starting assignment to the counters for either node count.
        for (nodes, legal) in [(2, true), (3, false)] {
            let machine = try TokenRingModel.makeMachine(configuration: .init(nodeCount: nodes, counterModulus: 1))
            #expect(try machine.assumptionsHold() == legal)
        }
    }

    @Test("Paxos commit registers both membership and intersection for the published quorum family")
    func paxosConfiguration() throws {
        let rendered = try renderCorpusValidation(PaxosCommitChecks.published.request).tlaBundle
        let assumptions = rendered.tla.split(separator: "\n").filter { $0.hasPrefix("ASSUME ") }
        #expect(assumptions == ["ASSUME quorumsUseAcceptors", "ASSUME quorumsIntersect"])
        let machine = try PaxosCommitModel.makeMachine(
            configuration: .init(quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]))
        #expect(try machine.assumptionsHold())
        // The published assumption excludes disjoint quorums.
        let disjoint = try PaxosCommitModel.makeMachine(configuration: .init(quorums: [[.a1], [.a2]]))
        #expect(try !disjoint.assumptionsHold())
    }
}
