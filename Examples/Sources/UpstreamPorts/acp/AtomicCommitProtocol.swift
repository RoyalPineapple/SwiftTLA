// Participants vote and a coordinator broadcasts the outcome in the simple-broadcast atomic
// commit protocol.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/acp/ACP_SB.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("AtomicCommitProtocol") @TLAModel
package struct AtomicCommitProtocolModel {
    package enum Member: String, CaseIterable {
        case p0, p1, p2
        case ap1 = "p1_OF_PARTICIPANT", ap2 = "p2_OF_PARTICIPANT", ap3 = "p3_OF_PARTICIPANT"
        package var tlaValue: TLAValue {
            switch self {
            case .p0, .p1, .p2: .constant(rawValue)
            case .ap1, .ap2, .ap3: .string(rawValue)
            }
        }
    }

    package enum Vote: CaseIterable {
        case yes, no, waiting
    }

    package enum Decision: CaseIterable {
        case undecided, commit, abort, notsent
    }

    package struct Participant: Hashable, Sendable {
        package var vote: Vote
        package var alive: Bool
        package var decision: Decision
        package var faulty: Bool
        package var voteSent: Bool
    }

    package struct Coordinator: Hashable, Sendable {
        package var request: TotalMap<Member, Bool>
        package var vote: TotalMap<Member, Vote>
        package var broadcast: TotalMap<Member, Decision>
        package var decision: Decision
        package var alive: Bool
        package var faulty: Bool
    }

    package let participants: Set<Member>

    private(set) package var participant: TotalMap<Member, Participant>
    private(set) package var coordinator: Coordinator

    var collecting: Bool { coordinator.alive && coordinator.decision == .undecided }
    var allRequested: Bool { coordinator.request.values.allSatisfy { $0 } }

    init(participants: Set<Member>) {
        self.participants = participants
        participant = #anyOf(TotalMap.all(from: participants, to: Self.initialParticipants))
        coordinator = Coordinator(
            request: TotalMap(keys: participants, repeating: false),
            vote: TotalMap(keys: participants, repeating: Vote.waiting),
            broadcast: TotalMap(keys: participants, repeating: Decision.notsent),
            decision: .undecided, alive: true, faulty: false)
    }

    static let initialParticipants = Set<Participant>([
        Participant(vote: Vote.yes, alive: true, decision: .undecided, faulty: false, voteSent: false),
        Participant(vote: Vote.no, alive: true, decision: .undecided, faulty: false, voteSent: false)
    ])

    @TLAName("request") @Action mutating func requestVote(@In(\Self.participants) member: Member) throws {
        try #when(coordinator.alive && !coordinator.request[member])
        coordinator.request[member] = true
    }

    @TLAName("getVote") @Action mutating func recordVote(@In(\Self.participants) member: Member) throws {
        try #when(collecting && allRequested && coordinator.vote[member] == .waiting && participant[member].voteSent)
        coordinator.vote[member] = participant[member].vote
    }

    @TLAName("detectFault") @Action mutating func abortOnMissingVoteFromFailedParticipant(@In(\Self.participants) member: Member) throws {
        try #when(collecting && allRequested && coordinator.vote[member] == .waiting)
        try #when(!participant[member].alive && !participant[member].voteSent)
        coordinator.decision = .abort
    }

    @TLAName("makeDecision") @Action mutating func decideFromVotes() throws {
        try #when(collecting)
        try #when(!coordinator.vote.values.contains(.waiting))
        if coordinator.vote.values.allSatisfy({ $0 == .yes }) {
            coordinator.decision = .commit
        } else {
            coordinator.decision = .abort
        }
    }

    @TLAName("coordBroadcast") @Action mutating func sendDecisionToParticipant(@In(\Self.participants) member: Member) throws {
        try #when(coordinator.alive && coordinator.decision != .undecided)
        try #when(coordinator.broadcast[member] == .notsent)
        coordinator.broadcast[member] = coordinator.decision
    }

    @TLAName("coordDie") @Action mutating func failCoordinator() throws {
        try #when(coordinator.alive)
        coordinator.alive = false
        coordinator.faulty = true
    }

    @Action mutating func sendVote(@In(\Self.participants) member: Member) throws {
        try #when(participant[member].alive && coordinator.request[member])
        participant[member].voteSent = true
    }

    @TLAName("abortOnVote") @Action mutating func abortAfterNoVote(@In(\Self.participants) member: Member) throws {
        try #when(participant[member].alive && participant[member].decision == .undecided)
        try #when(participant[member].voteSent && participant[member].vote == .no)
        participant[member].decision = .abort
    }

    @TLAName("abortOnTimeoutRequest") @Action mutating func abortIfCoordinatorFailedBeforeRequest(@In(\Self.participants) member: Member) throws {
        try #when(participant[member].alive && participant[member].decision == .undecided)
        try #when(!coordinator.alive && !coordinator.request[member])
        participant[member].decision = .abort
    }

    @TLAName("decide") @Action mutating func applyCoordinatorDecision(@In(\Self.participants) member: Member) throws {
        try #when(participant[member].alive && participant[member].decision == .undecided)
        try #when(coordinator.broadcast[member] != .notsent)
        participant[member].decision = coordinator.broadcast[member]
    }

    @TLAName("parDie") @Action mutating func failParticipant(@In(\Self.participants) member: Member) throws {
        try #when(participant[member].alive)
        participant[member].alive = false
        participant[member].faulty = true
    }

    @Fairness func participantProgress(@In(\Self.participants) member: Member) -> FairnessRule<Action> {
        .weak(anyOf: [.sendVote(member: member), .abortAfterNoVote(member: member),
            .abortIfCoordinatorFailedBeforeRequest(member: member), .applyCoordinatorDecision(member: member)])
    }

    @Fairness var coordinatorProgress: FairnessRule<Action> {
        .weak(anyOf: [.decideFromVotes, .requestVote, .recordVote,
            .abortOnMissingVoteFromFailedParticipant, .sendDecisionToParticipant])
    }

    @TLAName("TypeInv") @Invariant var typeInvariant: Bool {
        Set(participant.keys) == participants && participant.values.allSatisfy { member in
            member.vote != .waiting && member.decision != .notsent
        } && Set(coordinator.request.keys) == participants
            && Set(coordinator.vote.keys) == participants
            && Set(coordinator.broadcast.keys) == participants
            && !coordinator.broadcast.values.contains(.undecided)
            && coordinator.decision != .notsent
    }
}
