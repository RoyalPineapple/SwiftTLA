import PortRegistry
import PortTestScope
import SwiftTLA
import Testing
@testable import UpstreamParity
import UpstreamPorts

@Suite(PublishedPortsScope())
struct BroadcastAndConsensusTests {
    @Test func bothDeliveryProtocolsExportTheirChecks() throws {
        let broadcast = try renderCorpusValidation(FolkloreBroadcastChecks.upstream.request)
        let consensus = try renderCorpusValidation(BoscoChecks.fourProcesses.request)
        #expect(Set(broadcast.checkNames) == ["TypeOK", "UnforgLtl", "CorrLtl", "RelayLtl", "ReliableChan"])
        #expect(Set(consensus.checkNames) == ["TypeOK", "Lemma3_0", "Lemma3_1", "Lemma4_0", "Lemma4_1"])
    }

    @Test func receiveCanRelayAnEchoOrCrash() throws {
        let start = try #require(FolkloreBroadcastChecks.threeProcesses.request.initialMachines().first {
            $0.state.phases[1] == .v1 && $0.state.phases[2] == .v0 && $0.state.phases[3] == .v0
        })
        let broadcast = try #require(start.successors().first {
            $0.action == .deliverOrCrash(process: 1) && $0.machine.state.phases[1] == .ac
        })
        let replies = try broadcast.machine.successors().filter { $0.action == .deliverOrCrash(process: 2) }
        let delivered = replies.filter { !$0.machine.state.inboxes[2].isEmpty }
        let delayed = replies.filter { $0.machine.state.inboxes[2].isEmpty }
        #expect(Set(delivered.map { $0.machine.state.phases[2] }) == [.v0, .ac, .cr])
        #expect(Set(delayed.map { $0.machine.state.phases[2] }) == [.v0, .cr])
        #expect(delivered.allSatisfy { $0.machine.state.sent.count == ($0.machine.state.phases[2] == .ac ? 2 : 1) })
    }

    @Test func byzantineVotesFromOneSenderDoNotMakeAQuorum() throws {
        let start = try #require(BoscoChecks.fourProcesses.request.initialMachines().first {
            $0.state.phase.values.allSatisfy { $0 == .v0 }
        })
        let proposal = try #require(start.successors().first {
            $0.action == .receiveAndAdvance(process: 1) && $0.machine.state.phase[1] == .s0
                && $0.machine.state.received[1].isEmpty
        })
        let steps = try proposal.machine.successors().filter {
            $0.action == .receiveAndAdvance(process: 1) && $0.machine.state.received[1].count == 3
        }
        #expect(!steps.isEmpty)
        #expect(steps.allSatisfy { $0.machine.state.phase[1] == .s0 })
    }
}
