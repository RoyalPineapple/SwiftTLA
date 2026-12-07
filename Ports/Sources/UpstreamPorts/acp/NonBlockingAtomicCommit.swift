// This atomic commit protocol adds recovery steps so participants can decide despite failures.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/acp/ACP_NB.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum NonBlockingAtomicCommitModel {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case p0, p1
        package static var defaultValue: Self { .p0 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Vote: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case yes, no, waiting
        package static var defaultValue: Self { .waiting }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Decision: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case undecided, commit, abort, notsent
        package static var defaultValue: Self { .undecided }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Participant: Hashable, Sendable, FormalCollectionElement {
        package let vote: Vote
        package let alive: Bool
        package let decision: Decision
        package let faulty: Bool
        package let forward: FormalDictionary<Member, Decision>
        package let voteSent: Bool
    }

    package struct Coordinator: Hashable, Sendable {
        package let request: FormalDictionary<Member, Bool>
        package let vote: FormalDictionary<Member, Vote>
        package let broadcast: FormalDictionary<Member, Decision>
        package let decision: Decision
        package let alive: Bool
        package let faulty: Bool
    }

    package struct Configuration {
        package let participants: FormalSet<Member>
        package let decideBeforeForwarding: Bool
    }

    package struct State {
        package var participant: FormalDictionary<Member, Participant>
        package var coordinator: Coordinator
    }

    package enum Action: Hashable, Sendable {
        @TLAName("request") case requestVote(member: Member)
        @TLAName("getVote") case recordVote(member: Member)
        @TLAName("detectFault") case abortOnMissingVote(member: Member)
        @TLAName("coordBroadcast") case sendDecision(member: Member)
        case sendVote(member: Member)
        @TLAName("abortOnVote") case abortAfterNoVote(member: Member)
        @TLAName("abortOnTimeoutRequest") case abortBeforeVoteRequest(member: Member)
        @TLAName("forward") case forwardDecision(sender: Member, receiver: Member)
        @TLAName("preDecideOnForward") case stageForwardedDecision(receiver: Member, sender: Member)
        @TLAName("preDecide") case stageCoordinatorDecision(member: Member)
        @TLAName("decideNB") case decideAfterForwarding(member: Member)
        @TLAName("decide") case acceptCoordinatorDecision(member: Member)
        @TLAName("decideOnForward") case acceptForwardedDecision(receiver: Member, sender: Member)
        case abortOnTimeout(member: Member)
        @TLAName("parDie") case failParticipant(member: Member)
        @TLAName("makeDecision") case decideFromVotes
        @TLAName("coordDie") case failCoordinator
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "NonBlockingAtomicCommit") { (scope: SpecificationScope, config: Configuration.Fields) in
            let participants = config.participants
            // The faulty upstream variant delivers a decision before forwarding it to every peer.
            let decideBeforeForwarding = config.decideBeforeForwarding
            let unsent = FormalDictionary<Member, Decision>.mapping(over: participants) { _ in Decision.notsent }
            let initialParticipants = SetExpr<Vote>.literal(.yes, .no).mapping { vote in
                Participant.expression(vote: vote, alive: true, decision: Decision.undecided, faulty: false, forward: unsent, voteSent: false)
            }
            let state = State.initially(in: scope,
                participant: .oneOf(Functions(from: participants, to: initialParticipants)),
                coordinator: .value(Coordinator.expression(
                    request: FormalDictionary<Member, Bool>.mapping(over: participants) { _ in false },
                    vote: FormalDictionary<Member, Vote>.mapping(over: participants) { _ in Vote.waiting },
                    broadcast: unsent, decision: Decision.undecided, alive: true, faulty: false)))
            let collecting = state.coordinator.alive && state.coordinator.decision == Decision.undecided
            let allRequested = participants.allSatisfy { member in state.coordinator.request[member] }

            let request = Do(Action.Label.requestVote, over: participants) { member in
                Guard(state.coordinator.alive && !state.coordinator.request[member])
                state.coordinator.request[member].set(true)
            }
            let getVote = Do(Action.Label.recordVote, over: participants) { member in
                Guard(collecting && allRequested && state.coordinator.vote[member] == Vote.waiting && state.participant[member].voteSent)
                state.coordinator.vote[member].set(state.participant[member].vote)
            }
            let detectFault = Do(Action.Label.abortOnMissingVote, over: participants) { member in
                Guard(collecting && allRequested && state.coordinator.vote[member] == Vote.waiting)
                Guard(!state.participant[member].alive && !state.participant[member].voteSent)
                state.coordinator.decision.set(Decision.abort)
            }
            let makeDecision = Do(Action.Label.decideFromVotes, when: collecting) {
                Guard(participants.allSatisfy { member in state.coordinator.vote[member] != Vote.waiting })
                If(participants.allSatisfy { member in state.coordinator.vote[member] == Vote.yes }) {
                    state.coordinator.decision.set(Decision.commit)
                } else: {
                    state.coordinator.decision.set(Decision.abort)
                }
            }
            let coordBroadcast = Do(Action.Label.sendDecision, over: participants) { member in
                Guard(state.coordinator.alive && state.coordinator.decision != Decision.undecided)
                Guard(state.coordinator.broadcast[member] == Decision.notsent)
                state.coordinator.broadcast[member].set(state.coordinator.decision)
            }
            Do(Action.Label.failCoordinator, when: state.coordinator.alive) {
                state.coordinator.alive.set(false)
                state.coordinator.faulty.set(true)
            }

            let sendVote = Do(Action.Label.sendVote, over: participants) { member in
                Guard(state.participant[member].alive && state.coordinator.request[member])
                state.participant[member].voteSent.set(true)
            }
            let abortOnVote = Do(Action.Label.abortAfterNoVote, over: participants) { member in
                Guard(state.participant[member].alive && state.participant[member].decision == Decision.undecided)
                Guard(state.participant[member].voteSent && state.participant[member].vote == Vote.no)
                state.participant[member].decision.set(Decision.abort)
            }
            let abortOnTimeoutRequest = Do(Action.Label.abortBeforeVoteRequest, over: participants) { member in
                Guard(state.participant[member].alive && state.participant[member].decision == Decision.undecided)
                Guard(!state.coordinator.alive && !state.coordinator.request[member])
                state.participant[member].decision.set(Decision.abort)
            }
            let forward = Do(Action.Label.forwardDecision, over: participants, participants) { sender, receiver in
                Guard(sender != receiver && state.participant[sender].alive)
                let message = If(decideBeforeForwarding, then: state.participant[sender].decision, else: state.participant[sender].forward[sender])
                Guard(message != Decision.notsent)
                Guard(state.participant[sender].forward[receiver] == Decision.notsent)
                state.participant[sender].forward[receiver].set(message)
            }
            let preDecideOnForward = Do(Action.Label.stageForwardedDecision, over: participants, participants) { receiver, sender in
                Guard(!decideBeforeForwarding)
                Guard(receiver != sender && state.participant[receiver].alive)
                Guard(state.participant[receiver].forward[receiver] == Decision.notsent)
                Guard(state.participant[sender].forward[receiver] != Decision.notsent)
                state.participant[receiver].forward[receiver].set(state.participant[sender].forward[receiver])
            }
            let preDecide = Do(Action.Label.stageCoordinatorDecision, over: participants) { member in
                Guard(!decideBeforeForwarding)
                Guard(state.participant[member].alive && state.participant[member].forward[member] == Decision.notsent)
                Guard(state.coordinator.broadcast[member] != Decision.notsent)
                state.participant[member].forward[member].set(state.coordinator.broadcast[member])
            }
            let decideNB = Do(Action.Label.decideAfterForwarding, over: participants) { member in
                Guard(!decideBeforeForwarding)
                Guard(state.participant[member].alive)
                Guard(participants.allSatisfy { peer in state.participant[member].forward[peer] != Decision.notsent })
                state.participant[member].decision.set(state.participant[member].forward[member])
            }
            let decide = Do(Action.Label.acceptCoordinatorDecision, over: participants) { member in
                Guard(decideBeforeForwarding && state.participant[member].alive && state.participant[member].decision == Decision.undecided)
                Guard(state.coordinator.broadcast[member] != Decision.notsent)
                state.participant[member].decision.set(state.coordinator.broadcast[member])
            }
            let decideOnForward = Do(Action.Label.acceptForwardedDecision, over: participants, participants) { receiver, sender in
                Guard(decideBeforeForwarding && receiver != sender && state.participant[receiver].alive)
                Guard(state.participant[receiver].decision == Decision.undecided && state.participant[sender].forward[receiver] != Decision.notsent)
                state.participant[receiver].decision.set(state.participant[sender].forward[receiver])
            }
            let abortOnTimeout = Do(Action.Label.abortOnTimeout, over: participants) { member in
                Guard(state.participant[member].alive && state.participant[member].decision == Decision.undecided && !state.coordinator.alive)
                Guard(participants.allSatisfy { live in
                    !state.participant[live].alive || state.coordinator.broadcast[live] == Decision.notsent
                })
                Guard(participants.allSatisfy { sender in
                    state.participant[sender].alive || participants.allSatisfy { receiver in
                        !state.participant[receiver].alive || state.participant[sender].forward[receiver] == Decision.notsent
                    }
                })
                state.participant[member].decision.set(Decision.abort)
            }
            Do(Action.Label.failParticipant, over: participants) { member in
                Guard(state.participant[member].alive)
                state.participant[member].alive.set(false)
                state.participant[member].faulty.set(true)
            }

            WeakFairness(eachOf: [sendVote, abortOnVote, abortOnTimeoutRequest, forward, preDecideOnForward, abortOnTimeout, preDecide, decideNB, decide, decideOnForward])
            WeakFairness(anyOf: [makeDecision, request, getVote, detectFault, coordBroadcast])

            let anyCommit = participants.contains { member in state.participant[member].decision == Decision.commit }
            let anyAbort = participants.contains { member in state.participant[member].decision == Decision.abort }
            let anyFault = state.coordinator.faulty || participants.contains { member in state.participant[member].faulty }
            Temporal("AC1", .always(!anyCommit || !anyAbort))
            Temporal("AC2", .always(!anyCommit || participants.allSatisfy { member in state.participant[member].vote == Vote.yes }))
            Temporal("AC3_1", .always(!anyAbort || anyFault || participants.contains { member in state.participant[member].vote == Vote.no }))
            Temporal("AC4_alt", .alwaysStep(on: state.participant) { before, after in
                participants.allSatisfy { member in
                    (before[member].decision != Decision.commit || after[member].decision == Decision.commit)
                        && (before[member].decision != Decision.abort || after[member].decision == Decision.abort)
                }
            })
            Temporal("AC3_2", .eventually(anyFault || participants.allSatisfy { member in
                state.participant[member].decision == Decision.commit || state.participant[member].decision == Decision.abort
            }))
            Temporal("AC5", .eventually(participants.allSatisfy { member in
                state.participant[member].decision == Decision.commit || state.participant[member].decision == Decision.abort
                    || state.participant[member].faulty
            }))
        }
    }
}

package enum NonBlockingAtomicCommitChecks {
    package typealias Run = NonBlockingAtomicCommitModel.Machine.ValidationScenario

    package static var twoParticipants: Run {
        get {
            .run("twoParticipants",
                     configuration: .init(participants: [.p0, .p1], decideBeforeForwarding: false),
                     checking: [.AC1, .AC2, .AC3_1, .AC4_alt, .AC3_2, .AC5],
                     deadlock: nil)
        }
    }

    package static var earlyDecision: Run {
        get {
            .run("earlyDecision",
                     configuration: .init(participants: [.p0, .p1], decideBeforeForwarding: true),
                     checking: [],
                     expectingViolations: [.AC1],
                     deadlock: nil)
        }
    }

    package static let singleParticipant = Run.run("SingleParticipant",
        configuration: .init(participants: [.p1], decideBeforeForwarding: false),
        checking: [.AC1, .AC2, .AC3_1, .AC4_alt, .AC3_2, .AC5], deadlock: nil)

    package static let singleEarlyDecision = Run.run("SingleEarlyDecision",
        configuration: .init(participants: [.p1], decideBeforeForwarding: true), checking: [.AC1], deadlock: nil)

    package static var scenarios: [Run] { [twoParticipants, earlyDecision, singleParticipant, singleEarlyDecision] }
}
