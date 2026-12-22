import SwiftTLA
import Testing
@testable import UpstreamParity

struct CheckedTemporalComparisonTests {
    @Test func eachInitialChoiceKeepsTheOriginalNextRelation() throws {
        for (id, claims) in [
            ("conditional-temporal-claims", ["startsHere": 3, "convergesFromZero": 2]),
            ("transition-property-claims", ["composed": 2, "reachesLimitFromZero": 2])
        ] {
            let scenarios = try #require(try modelValidationScenarios(for: id))
            for scenario in scenarios {
                let graph = try renderCorpusValidation(scenario)
                #expect(graph is CheckedGraphSpecification)
                for (claim, count) in claims {
                    let parts = try #require(try graph.temporalObligationBundles(checking: claim))
                    #expect(Set(parts.map(\.cfg)).count == count)
                    for part in parts {
                        #expect(part.tla == graph.tlaBundle.tla)
                        #expect(part.cfg.contains("SPECIFICATION obligationSpec"))
                        #expect(part.cfg.contains("PROPERTY obligationProperty"))
                        #expect(!part.cfg.contains("PROPERTY \(claim)\n"))
                    }
                }
            }
        }
    }

    @Test func everyConfiguredMemberGetsItsOwnPairOfBranches() throws {
        let scenarios = try #require(try modelValidationScenarios(for: "recurring-population"))
        try #require(scenarios.count == 4)
        for (scenario, count) in zip(scenarios, [0, 2, 4, 2]) {
            let graph = try renderCorpusValidation(scenario)
            #expect(graph is CheckedGraphSpecification)
            let parts = try graph.temporalObligationBundles(checking: "EachProgress")
            #expect((parts?.count ?? 0) == count)
            #expect(try graph.temporalObligationBundles(checking: "EachVisits") == nil)
        }
    }
}
