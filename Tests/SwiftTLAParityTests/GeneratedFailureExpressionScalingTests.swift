import PortTestScope
import UpstreamPorts
import Testing
@testable import UpstreamParity

@Suite("Generated failure expressions", PublishedPortsScope())
struct GeneratedFailureExpressionScalingTests {
    @Test("Nested candidate failures stay bounded in the TLA+ sent to TLC")
    func nestedCandidateFailures() throws {
        let boulanger = try #require(BoulangerModel.Machine.validationScenarios().first)
        let parallel = try #require(DieHardestParallelModel.Machine.validationScenarios().first)
        for module in [try renderCorpusValidation(boulanger).tlaBundle.root.tla,
                       try renderCorpusValidation(parallel).tlaBundle.root.tla] {
            let longestLine = module.split(separator: "\n").map(\.utf8.count).max() ?? 0
            #expect(module.utf8.count < 1_000_000)
            #expect(longestLine < 65_536)
        }
    }
}
