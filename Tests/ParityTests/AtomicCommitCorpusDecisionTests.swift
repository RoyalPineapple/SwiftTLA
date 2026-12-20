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
                $0.state.participant[.p0].vote == .yes && $0.state.participant[.p1].vote == .yes
            })
            let prefix: [NonBlockingAtomicCommitModel.Machine.Action] = [
                .requestVote(member: .p0), .sendVote(member: .p0), .requestVote(member: .p1), .sendVote(member: .p1),
                .recordVote(member: .p0), .recordVote(member: .p1), .decideFromVotes, .sendDecision(member: .p0),
            ]
            for action in prefix { try machine.send(action) }
            if name == "twoParticipants" {
                #expect(try !machine.isEnabled(.acceptCoordinatorDecision(member: .p0)))
                try machine.send(.stageCoordinatorDecision(member: .p0))
                #expect(machine.state.participant[.p0].decision == .undecided)
            } else {
                try machine.send(.acceptCoordinatorDecision(member: .p0))
                try machine.send(.failParticipant(member: .p0))
                try machine.send(.failCoordinator)
                try machine.send(.abortOnTimeout(member: .p1))
                #expect(machine.state.participant[.p0].decision == .commit)
                #expect(machine.state.participant[.p1].decision == .abort)
            }
        }
    }
}

extension AtomicCommitCorpusDecisionTests {
    @Test func raynalReadsANoVoteOnTheFollowingStep() throws {
        let initial = try #require(RaynalAtomicCommitChecks.oneProcess.request.initialMachines().first {
            $0.state.phases[1] == .no && !$0.state.suspectsFailure[1]
        })
        let sent = try #require(initial.successors().first {
            $0.machine.state.phases[1] == .sent && !$0.machine.state.suspectsFailure[1]
        })
        let deliveries = try sent.machine.successors().filter {
            !$0.machine.state.inboxes[1].isEmpty && !$0.machine.state.suspectsFailure[1]
        }
        #expect(!deliveries.contains { $0.machine.state.phases[1] == .abort })
        let received = try #require(deliveries.first { $0.machine.state.phases[1] == .sent })
        #expect(try received.machine.successors().contains {
            $0.machine.state.phases[1] == .abort && !$0.machine.state.suspectsFailure[1]
        })
    }
}

extension AtomicCommitCorpusDecisionTests {
    @Test func simpleBroadcastRequiresAllThreeVotes() throws {
        for scenario in try AtomicCommitProtocolChecks.scenarios {
            let starts = try scenario.request.initialMachines()
            #expect(starts.count == 8)
            for start in starts {
                var machine = start
                let members = machine.state.participant.keys.sorted { $0.rawValue < $1.rawValue }
                for member in members { try machine.send(.requestVote(member: member)) }
                for member in members {
                    #expect(try !machine.isEnabled(.decideFromVotes))
                    try machine.send(.sendVote(member: member))
                    try machine.send(.recordVote(member: member))
                }
                try machine.send(.decideFromVotes)
                let unanimous = start.state.participant.values.allSatisfy { $0.vote == .yes }
                #expect(machine.state.coordinator.decision == (unanimous ? .commit : .abort))
            }
        }
    }
}
