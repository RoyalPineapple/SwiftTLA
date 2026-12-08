// Participants vote and a coordinator broadcasts the outcome in the simple-broadcast atomic
// commit protocol.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/acp/ACP_SB.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum AtomicCommitProtocolModel {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case p0, p1, p2
        case ap1 = "p1_OF_PARTICIPANT", ap2 = "p2_OF_PARTICIPANT", ap3 = "p3_OF_PARTICIPANT"
        package static var defaultValue: Self { .p0 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue {
            switch self {
            case .p0, .p1, .p2: .constant(rawValue)
            case .ap1, .ap2, .ap3: .string(rawValue)
            }
        }
    }

    package enum VoteSymbol: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case yes, no, waiting
        package static var defaultValue: Self { .waiting }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum DecisionSymbol: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case undecided, commit, abort, notsent
        package static var defaultValue: Self { .undecided }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    // AP uses quoted strings for the same tags that the simple broadcast configuration binds to model values.
    package enum VoteText: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case yes, no, waiting
        package static var defaultValue: Self { .waiting }
        package static let finiteValues = allCases
    }

    package enum DecisionText: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case undecided, commit, abort, notsent
        package static var defaultValue: Self { .undecided }
        package static let finiteValues = allCases
    }

    package typealias Vote = OneOf<VoteSymbol, VoteText>
    package typealias Decision = OneOf<DecisionSymbol, DecisionText>

    package struct Participant: Hashable, Sendable, FormalCollectionElement {
        package let vote: Vote
        package let alive: Bool
        package let decision: Decision
        package let faulty: Bool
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
        @TLADomain(FormalSet<FormalSet<Member>>([
            [], [.p0], [.p1], [.p2], [.p0, .p1], [.p0, .p2], [.p1, .p2], [.p0, .p1, .p2], [.ap1, .ap2, .ap3]
        ]))
        package let participants: FormalSet<Member>
        package let stringTags: Bool
    }

    package struct State {
        package var participant: FormalDictionary<Member, Participant>
        package var coordinator: Coordinator
    }

    package enum Action: Hashable, Sendable {
        @TLAName("request") case requestVote(member: Member)
        @TLAName("getVote") case recordVote(member: Member)
        @TLAName("detectFault") case abortOnMissingVoteFromFailedParticipant(member: Member)
        @TLAName("makeDecision") case decideFromVotes
        @TLAName("coordBroadcast") case sendDecisionToParticipant(member: Member)
        @TLAName("coordDie") case failCoordinator
        case sendVote(member: Member)
        @TLAName("abortOnVote") case abortAfterNoVote(member: Member)
        @TLAName("abortOnTimeoutRequest") case abortIfCoordinatorFailedBeforeRequest(member: Member)
        @TLAName("decide") case applyCoordinatorDecision(member: Member)
        @TLAName("parDie") case failParticipant(member: Member)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "AtomicCommitProtocol") { (scope: SpecificationScope, config: Configuration.Fields) in
            let participants = config.participants
            let stringTags = config.stringTags
            let yes = If(stringTags, then: VoteText.yes.assuming(Vote.self), else: VoteSymbol.yes.assuming(Vote.self))
            let no = If(stringTags, then: VoteText.no.assuming(Vote.self), else: VoteSymbol.no.assuming(Vote.self))
            let waiting = If(stringTags, then: VoteText.waiting.assuming(Vote.self), else: VoteSymbol.waiting.assuming(Vote.self))
            let undecided = If(stringTags, then: DecisionText.undecided.assuming(Decision.self), else: DecisionSymbol.undecided.assuming(Decision.self))
            let commit = If(stringTags, then: DecisionText.commit.assuming(Decision.self), else: DecisionSymbol.commit.assuming(Decision.self))
            let abort = If(stringTags, then: DecisionText.abort.assuming(Decision.self), else: DecisionSymbol.abort.assuming(Decision.self))
            let notsent = If(stringTags, then: DecisionText.notsent.assuming(Decision.self), else: DecisionSymbol.notsent.assuming(Decision.self))
            let initialParticipants = SetExpr<Vote>.literal(yes, no).mapping { vote in
                Participant.expression(vote: vote, alive: true, decision: undecided, faulty: false, voteSent: false)
            }
            let state = State.initially(in: scope,
                participant: .oneOf(Functions(from: participants, to: initialParticipants)),
                coordinator: .value(Coordinator.expression(
                    request: FormalDictionary<Member, Bool>.mapping(over: participants) { _ in false },
                    vote: FormalDictionary<Member, Vote>.mapping(over: participants) { _ in waiting },
                    broadcast: FormalDictionary<Member, Decision>.mapping(over: participants) { _ in notsent },
                    decision: undecided, alive: true, faulty: false)))
            let collecting = state.coordinator.alive && state.coordinator.decision == undecided
            let allRequested = participants.allSatisfy { member in state.coordinator.request[member] }

            let requestVote = Do(Action.Label.requestVote, over: participants) { member in
                Guard(state.coordinator.alive && !state.coordinator.request[member])
                state.coordinator.request[member].set(true)
            }
            let recordVote = Do(Action.Label.recordVote, over: participants) { member in
                Guard(collecting && allRequested && state.coordinator.vote[member] == waiting && state.participant[member].voteSent)
                state.coordinator.vote[member].set(state.participant[member].vote)
            }
            let abortOnMissingVoteFromFailedParticipant = Do(Action.Label.abortOnMissingVoteFromFailedParticipant, over: participants) { member in
                Guard(collecting && allRequested && state.coordinator.vote[member] == waiting)
                Guard(!state.participant[member].alive && !state.participant[member].voteSent)
                state.coordinator.decision.set(abort)
            }
            let decideFromVotes = Do(Action.Label.decideFromVotes, when: collecting) {
                Guard(participants.allSatisfy { member in state.coordinator.vote[member] != waiting })
                If(participants.allSatisfy { member in state.coordinator.vote[member] == yes }) {
                    state.coordinator.decision.set(commit)
                } else: {
                    state.coordinator.decision.set(abort)
                }
            }
            let sendDecisionToParticipant = Do(Action.Label.sendDecisionToParticipant, over: participants) { member in
                Guard(state.coordinator.alive && state.coordinator.decision != undecided)
                Guard(state.coordinator.broadcast[member] == notsent)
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
            let abortAfterNoVote = Do(Action.Label.abortAfterNoVote, over: participants) { member in
                Guard(state.participant[member].alive && state.participant[member].decision == undecided)
                Guard(state.participant[member].voteSent && state.participant[member].vote == no)
                state.participant[member].decision.set(abort)
            }
            let abortIfCoordinatorFailedBeforeRequest = Do(Action.Label.abortIfCoordinatorFailedBeforeRequest, over: participants) { member in
                Guard(state.participant[member].alive && state.participant[member].decision == undecided)
                Guard(!state.coordinator.alive && !state.coordinator.request[member])
                state.participant[member].decision.set(abort)
            }
            let applyCoordinatorDecision = Do(Action.Label.applyCoordinatorDecision, over: participants) { member in
                Guard(state.participant[member].alive && state.participant[member].decision == undecided)
                Guard(state.coordinator.broadcast[member] != notsent)
                state.participant[member].decision.set(state.coordinator.broadcast[member])
            }
            Do(Action.Label.failParticipant, over: participants) { member in
                Guard(state.participant[member].alive)
                state.participant[member].alive.set(false)
                state.participant[member].faulty.set(true)
            }

            WeakFairness(eachOf: [sendVote, abortAfterNoVote, abortIfCoordinatorFailedBeforeRequest, applyCoordinatorDecision])
            WeakFairness(anyOf: [decideFromVotes, requestVote, recordVote, abortOnMissingVoteFromFailedParticipant, sendDecisionToParticipant])

            Invariant("TypeInv") {
                state.participant.keys == participants.assuming(Set<Member>.self)
                participants.allSatisfy { member in
                    SetExpr<Vote>.literal(yes, no).contains(state.participant[member].vote)
                        && SetExpr<Decision>.literal(undecided, commit, abort).contains(state.participant[member].decision)
                        && Bool.all.contains(state.participant[member].alive)
                        && Bool.all.contains(state.participant[member].faulty)
                        && Bool.all.contains(state.participant[member].voteSent)
                }
                Functions(from: participants, to: Bool.all).contains(state.coordinator.request)
                Functions(from: participants, to: SetExpr<Vote>.literal(waiting, yes, no)).contains(state.coordinator.vote)
                Functions(from: participants, to: SetExpr<Decision>.literal(commit, abort, notsent)).contains(state.coordinator.broadcast)
                SetExpr<Decision>.literal(commit, abort, undecided).contains(state.coordinator.decision)
                Bool.all.contains(state.coordinator.alive)
                Bool.all.contains(state.coordinator.faulty)
            }
        }
    }
}

package enum AtomicCommitProtocolChecks {
    package typealias Run = AtomicCommitProtocolModel.Machine.ValidationScenario

    package static var simpleBroadcast: Run {
        get throws {
            try .run("simpleBroadcast",
                configuration: .init(participants: [.p0, .p1, .p2], stringTags: false),
                checking: [], deadlock: nil)
        }
    }

    package static var apSimpleBroadcast: Run {
        get throws {
            try .run("APACP_SB",
                configuration: .init(participants: [.ap1, .ap2, .ap3], stringTags: true),
                checking: [.TypeInv], deadlock: nil, behavior: .initialAndNext)
        }
    }

    package static var scenarios: [Run] { get throws { try [simpleBroadcast, apSimpleBroadcast] } }
}
