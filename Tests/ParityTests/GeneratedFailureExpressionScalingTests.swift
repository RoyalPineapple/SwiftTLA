import PortTestScope
import PortRegistry
import UpstreamPorts
import Testing
@testable import UpstreamParity

@Suite("Generated failure expressions", PublishedPortsScope())
struct GeneratedFailureExpressionScalingTests {
    @Test("Nested candidate failures stay bounded in the TLA+ sent to TLC")
    func nestedCandidateFailures() throws {
        let boulanger = BoulangerChecks.mcBoulanger.request
        let parallel = try #require(DieHardestParallelChecks.scenarios.map(\.request).first)
        for module in [try renderCorpusValidation(boulanger).tlaBundle.root.tla,
                       try renderCorpusValidation(parallel).tlaBundle.root.tla] {
            let longestLine = module.split(separator: "\n").map(\.utf8.count).max() ?? 0
            #expect(module.utf8.count < 1_000_000)
            #expect(longestLine < 65_536)
        }
    }
}
