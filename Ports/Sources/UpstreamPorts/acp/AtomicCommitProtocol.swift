// Participants vote and a coordinator broadcasts the outcome in the simple-broadcast atomic
// commit protocol.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/acp/ACP_SB.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "AtomicCommitProtocol")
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

    package enum VoteSymbol: CaseIterable {
        case yes, no, waiting
        package static var defaultValue: Self { .waiting }
    }

    package enum DecisionSymbol: CaseIterable {
        case undecided, commit, abort, notsent
    }

    // AP uses quoted strings for the same tags that the simple broadcast configuration binds to model values.
    package enum VoteText: String, CaseIterable {
        case yes, no, waiting
        package static var defaultValue: Self { .waiting }
    }

    package enum DecisionText: String, CaseIterable {
        case undecided, commit, abort, notsent
    }

    package typealias Vote = OneOf<VoteSymbol, VoteText>
    package typealias Decision = OneOf<DecisionSymbol, DecisionText>

    package struct Participant: Hashable, Sendable {
        package var vote: Vote
        package var alive: Bool
        package var decision: Decision
        package var faulty: Bool
        package var voteSent: Bool
    }

    package struct Coordinator: Hashable, Sendable {
        package var request: [Member: Bool]
        package var vote: [Member: Vote]
        package var broadcast: [Member: Decision]
        package var decision: Decision
        package var alive: Bool
        package var faulty: Bool
    }

    @TLADomain(Set<Set<Member>>([
        [], [.p0], [.p1], [.p2], [.p0, .p1], [.p0, .p2], [.p1, .p2], [.p0, .p1, .p2], [.ap1, .ap2, .ap3]
    ]))
    package let participants: Set<Member>
    package let stringTags: Bool

    private(set) package var participant: [Member: Participant]
    private(set) package var coordinator: Coordinator

    var yes: Vote { Self.yesVote(stringTags) }
    var no: Vote { Self.noVote(stringTags) }
    var waiting: Vote { Self.waitingVote(stringTags) }
    var undecided: Decision { Self.undecidedDecision(stringTags) }
    var commit: Decision { Self.commitDecision(stringTags) }
    var abort: Decision { Self.abortDecision(stringTags) }
    var notsent: Decision { Self.unsentDecision(stringTags) }
    var collecting: Bool { coordinator.alive && coordinator.decision == undecided }
    var allRequested: Bool { participants.allSatisfy { member in coordinator.request[member]! } }

    init(participants: Set<Member>, stringTags: Bool) {
        self.participants = participants
        self.stringTags = stringTags
        participant = anyOf(Dictionary.all(from: participants, to: Self.initialParticipants(stringTags)))
        coordinator = Self.initialCoordinator(participants, stringTags)
    }

    static func yesVote(_ strings: Bool) -> Vote { strings ? Vote.second(VoteText.yes) : Vote.first(VoteSymbol.yes) }
    static func noVote(_ strings: Bool) -> Vote { strings ? Vote.second(VoteText.no) : Vote.first(VoteSymbol.no) }
    static func waitingVote(_ strings: Bool) -> Vote { strings ? Vote.second(VoteText.waiting) : Vote.first(VoteSymbol.waiting) }
    static func undecidedDecision(_ strings: Bool) -> Decision {
        strings ? Decision.second(DecisionText.undecided) : Decision.first(DecisionSymbol.undecided)
    }
    static func commitDecision(_ strings: Bool) -> Decision {
        strings ? Decision.second(DecisionText.commit) : Decision.first(DecisionSymbol.commit)
    }
    static func abortDecision(_ strings: Bool) -> Decision {
        strings ? Decision.second(DecisionText.abort) : Decision.first(DecisionSymbol.abort)
    }
    static func unsentDecision(_ strings: Bool) -> Decision {
        strings ? Decision.second(DecisionText.notsent) : Decision.first(DecisionSymbol.notsent)
    }

    static func initialParticipants(_ strings: Bool) -> Set<Participant> {
        Set(Set([yesVote(strings), noVote(strings)]).map { vote in
            Participant(vote: vote, alive: true, decision: undecidedDecision(strings), faulty: false, voteSent: false)
        })
    }

    static func initialCoordinator(_ participants: Set<Member>, _ strings: Bool) -> Coordinator {
        Coordinator(request: Dictionary(uniqueKeysWithValues: participants.map { member in (member, false) }),
            vote: Dictionary(uniqueKeysWithValues: participants.map { member in (member, waitingVote(strings)) }),
            broadcast: Dictionary(uniqueKeysWithValues: participants.map { member in (member, unsentDecision(strings)) }),
            decision: undecidedDecision(strings), alive: true, faulty: false)
    }

    @TLAName("request") @Action mutating func requestVote(@In(\Self.participants) member: Member) throws {
        try require(coordinator.alive && !coordinator.request[member]!)
        coordinator.request[member] = true
    }
    @TLAName("getVote") @Action mutating func recordVote(@In(\Self.participants) member: Member) throws {
        try require(collecting && allRequested && coordinator.vote[member]! == waiting && participant[member]!.voteSent)
        coordinator.vote[member] = participant[member]!.vote
    }
    @TLAName("detectFault") @Action mutating func abortOnMissingVoteFromFailedParticipant(@In(\Self.participants) member: Member) throws {
        try require(collecting && allRequested && coordinator.vote[member]! == waiting)
        try require(!participant[member]!.alive && !participant[member]!.voteSent)
        coordinator.decision = abort
    }
    @TLAName("makeDecision") @Action mutating func decideFromVotes() throws {
        try require(collecting)
        try require(participants.allSatisfy { member in coordinator.vote[member]! != waiting })
        if participants.allSatisfy({ member in coordinator.vote[member]! == yes }) {
            coordinator.decision = commit
        } else {
            coordinator.decision = abort
        }
    }
    @TLAName("coordBroadcast") @Action mutating func sendDecisionToParticipant(@In(\Self.participants) member: Member) throws {
        try require(coordinator.alive && coordinator.decision != undecided)
        try require(coordinator.broadcast[member]! == notsent)
        coordinator.broadcast[member] = coordinator.decision
    }
    @TLAName("coordDie") @Action mutating func failCoordinator() throws {
        try require(coordinator.alive)
        coordinator.alive = false
        coordinator.faulty = true
    }

    @Action mutating func sendVote(@In(\Self.participants) member: Member) throws {
        try require(participant[member]!.alive && coordinator.request[member]!)
        participant[member]!.voteSent = true
    }
    @TLAName("abortOnVote") @Action mutating func abortAfterNoVote(@In(\Self.participants) member: Member) throws {
        try require(participant[member]!.alive && participant[member]!.decision == undecided)
        try require(participant[member]!.voteSent && participant[member]!.vote == no)
        participant[member]!.decision = abort
    }
    @TLAName("abortOnTimeoutRequest") @Action mutating func abortIfCoordinatorFailedBeforeRequest(@In(\Self.participants) member: Member) throws {
        try require(participant[member]!.alive && participant[member]!.decision == undecided)
        try require(!coordinator.alive && !coordinator.request[member]!)
        participant[member]!.decision = abort
    }
    @TLAName("decide") @Action mutating func applyCoordinatorDecision(@In(\Self.participants) member: Member) throws {
        try require(participant[member]!.alive && participant[member]!.decision == undecided)
        try require(coordinator.broadcast[member]! != notsent)
        participant[member]!.decision = coordinator.broadcast[member]!
    }
    @TLAName("parDie") @Action mutating func failParticipant(@In(\Self.participants) member: Member) throws {
        try require(participant[member]!.alive)
        participant[member]!.alive = false
        participant[member]!.faulty = true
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
        Set(participant.keys) == participants && participants.allSatisfy { member in
            Set([yes, no]).contains(participant[member]!.vote)
                && Set([undecided, commit, abort]).contains(participant[member]!.decision)
        } && Dictionary.all(from: participants, to: [false, true]).contains(coordinator.request)
            && Dictionary.all(from: participants, to: Set([waiting, yes, no])).contains(coordinator.vote)
            && Dictionary.all(from: participants, to: Set([commit, abort, notsent])).contains(coordinator.broadcast)
            && Set([commit, abort, undecided]).contains(coordinator.decision)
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
