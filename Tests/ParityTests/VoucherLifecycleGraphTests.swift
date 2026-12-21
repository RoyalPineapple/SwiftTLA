import PortRegistry
import PortTestScope
import Testing
import UpstreamPorts
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct VoucherLifecycleGraphTests {
    @Test func aTransferKeepsTheVoucherValid() throws {
        let graph = try VoucherLifeCycleChecks.oneVoucher.request.explore(maximumStates: 10)
        #expect(graph.transitions.count == 4)
        #expect(graph.safetyViolations.isEmpty)
        let active = try #require(graph.transitions.keys.first { $0.state.voucherStatus[.v2] == .valid })
        let choices = try #require(graph.transitions[active])
        #expect(choices.count == 3)
        #expect(choices.filter { $0.target == active }.count == 1)
        #expect(Set(choices.map { $0.target.state.voucherStatus[.v2] }) == [.valid, .redeemed, .cancelled])
    }

    @Test func bothParticipantsMustPrepareBeforeIssue() throws {
        let graph = try VoucherIssueChecks.singleVoucher.request.explore(maximumStates: 100)
        #expect(graph.safetyViolations.isEmpty)
        let issued = graph.transitions.keys.filter { $0.state.voucherStatus[.v1] == .valid }
        #expect(!issued.isEmpty)
        for snapshot in issued {
            #expect(snapshot.state.preparedParticipants == [.holder1, .issuer1])
        }
    }
}
