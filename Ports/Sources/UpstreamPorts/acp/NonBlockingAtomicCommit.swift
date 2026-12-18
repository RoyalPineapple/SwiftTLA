// This atomic commit protocol adds recovery steps so participants can decide despite failures.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/acp/ACP_NB.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "NonBlockingAtomicCommit")
package struct NonBlockingAtomicCommitModel {
    package enum Member: CaseIterable {
        case p0, p1
    }

    package enum Vote: CaseIterable {
        case yes, no, waiting
        package static var defaultValue: Self { .waiting }
    }

    package enum Decision: CaseIterable {
        case undecided, commit, abort, notsent
    }

    package struct Participant: Hashable, Sendable {
        package var vote: Vote
        package var alive: Bool
        package var decision: Decision
        package var faulty: Bool
        package var forward: [Member: Decision]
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

    package let participants: Set<Member>
    package let decideBeforeForwarding: Bool

    private(set) package var participant: [Member: Participant]
    private(set) package var coordinator: Coordinator

    var collecting: Bool { coordinator.alive && coordinator.decision == .undecided }
    var allRequested: Bool { participants.allSatisfy { member in coordinator.request[member]! } }
    var anyCommit: Bool { participants.contains { member in participant[member]!.decision == .commit } }
    var anyAbort: Bool { participants.contains { member in participant[member]!.decision == .abort } }
    var anyFault: Bool { coordinator.faulty || participants.contains { member in participant[member]!.faulty } }

    init(participants: Set<Member>, decideBeforeForwarding: Bool) {
        self.participants = participants
        self.decideBeforeForwarding = decideBeforeForwarding
        participant = anyOf(Dictionary.all(from: participants, to: Self.initialParticipants(participants)))
        coordinator = Self.initialCoordinator(participants)
    }

    static func unsent(_ participants: Set<Member>) -> [Member: Decision] {
        Dictionary(uniqueKeysWithValues: participants.map { member in (member, Decision.notsent) })
    }

    static func initialParticipants(_ participants: Set<Member>) -> Set<Participant> {
        Set(Set([Vote.yes, Vote.no]).map { vote in
            Participant(vote: vote, alive: true, decision: .undecided, faulty: false, forward: unsent(participants), voteSent: false)
        })
    }

    static func initialCoordinator(_ participants: Set<Member>) -> Coordinator {
        Coordinator(request: Dictionary(uniqueKeysWithValues: participants.map { member in (member, false) }),
            vote: Dictionary(uniqueKeysWithValues: participants.map { member in (member, Vote.waiting) }),
            broadcast: unsent(participants), decision: .undecided, alive: true, faulty: false)
    }

    @TLAName("request") @Action mutating func requestVote(@In(\Self.participants) member: Member) throws {
        try require(coordinator.alive && !coordinator.request[member]!)
        coordinator.request[member] = true
    }
    @TLAName("getVote") @Action mutating func recordVote(@In(\Self.participants) member: Member) throws {
        try require(collecting && allRequested && coordinator.vote[member]! == Vote.waiting && participant[member]!.voteSent)
        coordinator.vote[member] = participant[member]!.vote
    }
    @TLAName("detectFault") @Action mutating func abortOnMissingVote(@In(\Self.participants) member: Member) throws {
        try require(collecting && allRequested && coordinator.vote[member]! == Vote.waiting)
        try require(!participant[member]!.alive && !participant[member]!.voteSent)
        coordinator.decision = Decision.abort
    }
    @TLAName("makeDecision") @Action mutating func decideFromVotes() throws {
        try require(collecting)
        try require(participants.allSatisfy { member in coordinator.vote[member]! != Vote.waiting })
        if participants.allSatisfy({ member in coordinator.vote[member]! == Vote.yes }) {
            coordinator.decision = Decision.commit
        } else {
            coordinator.decision = Decision.abort
        }
    }
    @TLAName("coordBroadcast") @Action mutating func sendDecision(@In(\Self.participants) member: Member) throws {
        try require(coordinator.alive && coordinator.decision != Decision.undecided)
        try require(coordinator.broadcast[member]! == Decision.notsent)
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
        try require(participant[member]!.alive && participant[member]!.decision == Decision.undecided)
        try require(participant[member]!.voteSent && participant[member]!.vote == Vote.no)
        participant[member]!.decision = Decision.abort
    }
    @TLAName("abortOnTimeoutRequest") @Action mutating func abortBeforeVoteRequest(@In(\Self.participants) member: Member) throws {
        try require(participant[member]!.alive && participant[member]!.decision == Decision.undecided)
        try require(!coordinator.alive && !coordinator.request[member]!)
        participant[member]!.decision = Decision.abort
    }
    @TLAName("forward") @Action mutating func forwardDecision(@In(\Self.participants) sender: Member, @In(\Self.participants) receiver: Member) throws {
        try require(sender != receiver && participant[sender]!.alive)
        let message = decideBeforeForwarding ? participant[sender]!.decision : participant[sender]!.forward[sender]!
        try require(message != Decision.notsent)
        try require(participant[sender]!.forward[receiver]! == Decision.notsent)
        participant[sender]!.forward[receiver] = message
    }
    @TLAName("preDecideOnForward") @Action mutating func stageForwardedDecision(@In(\Self.participants) receiver: Member, @In(\Self.participants) sender: Member) throws {
        try require(!decideBeforeForwarding)
        try require(receiver != sender && participant[receiver]!.alive)
        try require(participant[receiver]!.forward[receiver]! == Decision.notsent)
        try require(participant[sender]!.forward[receiver]! != Decision.notsent)
        participant[receiver]!.forward[receiver] = participant[sender]!.forward[receiver]!
    }
    @TLAName("preDecide") @Action mutating func stageCoordinatorDecision(@In(\Self.participants) member: Member) throws {
        try require(!decideBeforeForwarding)
        try require(participant[member]!.alive && participant[member]!.forward[member]! == Decision.notsent)
        try require(coordinator.broadcast[member]! != Decision.notsent)
        participant[member]!.forward[member] = coordinator.broadcast[member]!
    }
    @TLAName("decideNB") @Action mutating func decideAfterForwarding(@In(\Self.participants) member: Member) throws {
        try require(!decideBeforeForwarding)
        try require(participant[member]!.alive)
        try require(participants.allSatisfy { peer in participant[member]!.forward[peer]! != Decision.notsent })
        participant[member]!.decision = participant[member]!.forward[member]!
    }
    @TLAName("decide") @Action mutating func acceptCoordinatorDecision(@In(\Self.participants) member: Member) throws {
        try require(decideBeforeForwarding && participant[member]!.alive && participant[member]!.decision == Decision.undecided)
        try require(coordinator.broadcast[member]! != Decision.notsent)
        participant[member]!.decision = coordinator.broadcast[member]!
    }
    @TLAName("decideOnForward") @Action mutating func acceptForwardedDecision(@In(\Self.participants) receiver: Member, @In(\Self.participants) sender: Member) throws {
        try require(decideBeforeForwarding && receiver != sender && participant[receiver]!.alive)
        try require(participant[receiver]!.decision == Decision.undecided && participant[sender]!.forward[receiver]! != Decision.notsent)
        participant[receiver]!.decision = participant[sender]!.forward[receiver]!
    }
    @Action mutating func abortOnTimeout(@In(\Self.participants) member: Member) throws {
        try require(participant[member]!.alive && participant[member]!.decision == Decision.undecided && !coordinator.alive)
        try require(participants.allSatisfy { live in
            !participant[live]!.alive || coordinator.broadcast[live]! == Decision.notsent
        })
        try require(participants.allSatisfy { sender in
            participant[sender]!.alive || participants.allSatisfy { receiver in
                !participant[receiver]!.alive || participant[sender]!.forward[receiver]! == Decision.notsent
            }
        })
        participant[member]!.decision = Decision.abort
    }
    @TLAName("parDie") @Action mutating func failParticipant(@In(\Self.participants) member: Member) throws {
        try require(participant[member]!.alive)
        participant[member]!.alive = false
        participant[member]!.faulty = true
    }

    @Fairness func participantProgress(@In(\Self.participants) member: Member) -> FairnessRule<Action> {
        .weak(anyOf: [.sendVote(member: member), .abortAfterNoVote(member: member), .abortBeforeVoteRequest(member: member),
            .forwardDecision(sender: member), .stageForwardedDecision(receiver: member), .abortOnTimeout(member: member),
            .stageCoordinatorDecision(member: member), .decideAfterForwarding(member: member),
            .acceptCoordinatorDecision(member: member), .acceptForwardedDecision(receiver: member)])
    }

    @Fairness var coordinatorProgress: FairnessRule<Action> {
        .weak(anyOf: [.decideFromVotes, .requestVote, .recordVote, .abortOnMissingVote, .sendDecision])
    }

    @TLAName("AC1") @Temporal var agreement: TemporalProperty { .always(!anyCommit || !anyAbort) }
    @TLAName("AC2") @Temporal var commitValidity: TemporalProperty {
        .always(!anyCommit || participants.allSatisfy { member in participant[member]!.vote == .yes })
    }
    @TLAName("AC3_1") @Temporal var abortValidity: TemporalProperty {
        .always(!anyAbort || anyFault || participants.contains { member in participant[member]!.vote == .no })
    }
    @TLAName("AC4_alt") @Temporal var stableDecisions: TemporalProperty {
        .alwaysStep(on: participant) { before, after in
            participants.allSatisfy { member in
                (before[member]!.decision != Decision.commit || after[member]!.decision == Decision.commit)
                    && (before[member]!.decision != Decision.abort || after[member]!.decision == Decision.abort)
            }
        }
    }
    @TLAName("AC3_2") @Temporal var eventualDecisionOrFault: TemporalProperty {
        .eventually(anyFault || participants.allSatisfy { member in
            participant[member]!.decision == .commit || participant[member]!.decision == .abort
        })
    }
    @TLAName("AC5") @Temporal var eventualDecision: TemporalProperty {
        .eventually(participants.allSatisfy { member in
            participant[member]!.decision == .commit || participant[member]!.decision == .abort || participant[member]!.faulty
        })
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
