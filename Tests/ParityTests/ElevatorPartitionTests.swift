import PortRegistry
import PortTestScope
import SwiftTLA
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct ElevatorPartitionTests {
    @Test func eachFloorDirectionAndEachRiderHasTwoConditionalBranches() throws {
        for (port, count) in try [
            (MultiCarElevatorChecks.elevatorLivenessMedium, 12),
            (MultiCarElevatorChecks.elevatorLivenessLarge, 16)
        ] {
            let graph = try renderCorpusValidation(port.request)
            let parts = try #require(try graph.temporalObligationBundles(checking: "TemporalInvariant"))
            // Two directions at every floor, plus each of the two riders.
            #expect(parts.count == count)
            #expect(Set(parts.map(\.cfg)).count == count)
            #expect(parts.allSatisfy { $0.tla == graph.tlaBundle.tla })
            #expect(graph.tlaBundle.tla.contains("[floor |-> 0, direction |-> \"Stationary\", person |-> p2]"))
            #expect(graph.tlaBundle.tla.contains("[floor |-> 2, direction |-> \"Down\", person |-> p1]"))
        }
        let safety = try renderCorpusValidation(MultiCarElevatorChecks.elevatorSafetySmall.request)
        #expect(throws: EvidenceFormatError.self) {
            try safety.temporalObligationBundles(checking: "TemporalInvariant")
        }
    }
}
