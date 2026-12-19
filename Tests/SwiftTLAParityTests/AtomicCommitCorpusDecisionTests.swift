import UpstreamPorts
import PortRegistry
import Testing
import UpstreamParity

struct AtomicCommitCorpusDecisionTests {
    @Test("the published failure trace needs a decision before forwarding")
    func earlyDecisionSplitsParticipants() throws {
        let scenarios = NonBlockingAtomicCommitChecks.scenarios.map(\.request)
        for name in ["twoParticipants", "earlyDecision"] {
            let scenario = try #require(scenarios.first { $0.name == name })
            var machine = try #require(scenario.initialMachines().first {
                $0.state.participant[.p0]?.vote == .yes && $0.state.participant[.p1]?.vote == .yes
            })
            let prefix: [NonBlockingAtomicCommitModel.Machine.Action] = [
                .requestVote(member: .p0), .sendVote(member: .p0), .requestVote(member: .p1), .sendVote(member: .p1),
                .recordVote(member: .p0), .recordVote(member: .p1), .decideFromVotes, .sendDecision(member: .p0),
            ]
            for action in prefix { try machine.send(action) }
            if name == "twoParticipants" {
                #expect(try !machine.isEnabled(.acceptCoordinatorDecision(member: .p0)))
                try machine.send(.stageCoordinatorDecision(member: .p0))
                #expect(machine.state.participant[.p0]?.decision == .undecided)
            } else {
                try machine.send(.acceptCoordinatorDecision(member: .p0))
                try machine.send(.failParticipant(member: .p0))
                try machine.send(.failCoordinator)
                try machine.send(.abortOnTimeout(member: .p1))
                #expect(machine.state.participant[.p0]?.decision == .commit)
                #expect(machine.state.participant[.p1]?.decision == .abort)
            }
        }
    }
}
