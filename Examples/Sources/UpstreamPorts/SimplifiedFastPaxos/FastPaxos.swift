// A coordinator opens fast rounds in which acceptors vote for their own proposals, and resolves collisions in classic rounds.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SimplifiedFastPaxos/FastPaxos.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("FastPaxos") @TLAModel
package struct FastPaxosModel {
    package enum Replica: CaseIterable {
        case r1, r2, r3, r4
    }
    /// Upstream's model values: the proposable values, plus `none` (nothing yet) and `any` (an open fast round).
    package enum Value: CaseIterable {
        case v1, v2, v3, none, any
    }
    /// Fast Paxos sends only phase 2 messages: the coordinator's proposals and the acceptors' votes.
    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("P2a") case proposal(ballot: Int, value: Value)
        @TLAName("P2b") case vote(ballot: Int, acceptor: Replica, value: Value)
    }
    package struct Vote: Hashable, Sendable {
        package let ballot: Int
        package let acceptor: Replica
        package let value: Value
    }

    package let replicas: Set<Replica>
    package let values: Set<Value>
    package let ballots: Set<Int>
    package let fastBallots: Set<Int>
    package let quorums: Set<Set<Replica>>
    package let fastQuorums: Set<Set<Replica>>

    private(set) package var messages: Set<Message> = []
    private(set) package var decision: Value = .none
    private(set) package var maxBallot: TotalMap<Replica, Int>
    @TLAName("maxVBallot") private(set) package var lastVoteBallot: TotalMap<Replica, Int>
    @TLAName("maxValue") private(set) package var lastVoteValue: TotalMap<Replica, Value>
    /// The value the coordinator picked to resolve a collision.
    @TLAName("cValue") private(set) package var coordinatorValue: Value = .none

    init(replicas: Set<Replica>, values: Set<Value>, ballots: Set<Int>, fastBallots: Set<Int>,
         quorums: Set<Set<Replica>>, fastQuorums: Set<Set<Replica>>) {
        self.replicas = replicas
        self.values = values
        self.ballots = ballots
        self.fastBallots = fastBallots
        self.quorums = quorums
        self.fastQuorums = fastQuorums
        maxBallot = TotalMap(keys: replicas, repeating: 0)
        lastVoteBallot = TotalMap(keys: replicas, repeating: 0)
        lastVoteValue = TotalMap(keys: replicas, repeating: Value.none)
    }

    var classicBallots: Set<Int> { ballots.subtracting(fastBallots) }
    var undecidedOrValue: Set<Value> { values.union([Value.none]) }
    var votes: Set<Vote> {
        Set(messages.compactMap { message -> Vote? in
            if case let .vote(ballot, acceptor, value) = message {
                return Vote(ballot: ballot, acceptor: acceptor, value: value)
            }
            return nil
        })
    }

    /// The votes cast in `ballot` by members of `quorum`.
    func quorumVotes(in ballot: Int, from quorum: Set<Replica>) -> Set<Vote> {
        votes.filter { vote in vote.ballot == ballot && quorum.contains(vote.acceptor) }
    }

    func everyoneVoted(_ quorum: Set<Replica>, _ replies: Set<Vote>) -> Bool {
        quorum.allSatisfy { acceptor in replies.contains { vote in vote.acceptor == acceptor } }
    }

    /// Upstream `IsMajorityValue(M, v)`: more than half the votes in `replies` are for `value`.
    func isMajority(_ value: Value, in replies: Set<Vote>) -> Bool {
        replies.count / 2 < replies.filter { vote in vote.value == value }.count
    }

    @Assumption var validValues: Bool { !values.contains(.any) && !values.contains(.none) }
    @Assumption var validBallots: Bool { ballots.allSatisfy { ballot in ballot >= 0 } && ballots.contains(0) }
    @Assumption var quorumMajorities: Bool {
        quorums.allSatisfy { quorum in quorum.isSubset(of: replicas) && replicas.count / 2 < quorum.count }
    }
    @Assumption var intersectingQuorums: Bool {
        quorums.allSatisfy { quorum in quorums.allSatisfy { other in !quorum.intersection(other).isEmpty } }
    }
    @Assumption var fastQuorumSizes: Bool {
        fastQuorums.allSatisfy { quorum in quorum.isSubset(of: replicas) && (3 * replicas.count) / 4 <= quorum.count }
    }
    @Assumption var intersectingFastQuorums: Bool {
        fastQuorums.allSatisfy { quorum in fastQuorums.allSatisfy { other in !quorum.intersection(other).isEmpty } }
            && quorums.allSatisfy { quorum in
                fastQuorums.allSatisfy { first in
                    fastQuorums.allSatisfy { second in !quorum.intersection(first).intersection(second).isEmpty }
                }
            }
    }

    /// The coordinator opens a fast round: any acceptor may vote for a value of its own.
    @TLAName("FastAny") @Action mutating func openFastRound() throws {
        let ballot = try #oneOf(fastBallots)
        messages.insert(Message.proposal(ballot: ballot, value: .any))
    }

    /// An acceptor answers an open fast round with its own proposal, once per round.
    @TLAName("FastPropose") @Action mutating func propose() throws {
        let acceptor = try #oneOf(replicas)
        let ballot = try #oneOf(ballots)
        try #when(messages.contains(Message.proposal(ballot: ballot, value: .any)))
        let value = try #oneOf(values)
        try #when(maxBallot[acceptor] <= ballot)
        try #when(lastVoteValue[acceptor] == .none || lastVoteValue[acceptor] == value)
        try #when(!votes.contains { vote in vote.ballot == ballot && vote.acceptor == acceptor })
        maxBallot[acceptor] = ballot
        lastVoteBallot[acceptor] = ballot
        lastVoteValue[acceptor] = value
        messages.insert(Message.vote(ballot: ballot, acceptor: acceptor, value: value))
    }

    /// A value is chosen when a fast quorum voted for it, and only for it, in a fast round.
    @Fair(.strong) @TLAName("FastDecide") @Action mutating func decideFast() throws {
        let ballot = try #oneOf(fastBallots)
        let quorum = try #oneOf(fastQuorums)
        let replies = quorumVotes(in: ballot, from: quorum)
        try #when(everyoneVoted(quorum, replies))
        let voted = Set(replies.map { vote in vote.value })
        try #when(voted.count == 1)
        let value = try #oneOf(voted)
        decision = value
    }

    /// After a collision in a fast round, the coordinator proposes one value in a later classic round:
    /// the fast quorum's majority value if there is one, otherwise any value that was voted for.
    @TLAName("ClassicAccept") @Action mutating func resolveCollision() throws {
        let ballot = try #oneOf(classicBallots)
        let fastBallot = try #oneOf(fastBallots)
        let quorum = try #oneOf(fastQuorums)
        let value = try #oneOf(values)
        try #when(fastBallot < ballot)
        try #when(coordinatorValue == .none || coordinatorValue == value)
        try #when(!messages.contains { message in
            if case let .proposal(proposed, _) = message { return proposed == ballot }
            return false
        })
        let replies = quorumVotes(in: fastBallot, from: quorum)
        try #when(everyoneVoted(quorum, replies))
        let voted = Set(replies.map { vote in vote.value })
        try #when(voted.count > 1)
        if voted.contains(where: { candidate in isMajority(candidate, in: replies) }) {
            try #when(isMajority(value, in: replies))
        } else {
            try #when(voted.contains(value))
        }
        coordinatorValue = value
        messages.insert(Message.proposal(ballot: ballot, value: value))
    }

    /// Phase 2b of a classic round, as in Paxos.
    @TLAName("ClassicAccepted") @Action mutating func accept() throws {
        let acceptor = try #oneOf(replicas)
        let ballot = try #oneOf(ballots)
        let value = try #oneOf(values)
        try #when(messages.contains(Message.proposal(ballot: ballot, value: value)))
        try #when(maxBallot[acceptor] <= ballot)
        maxBallot[acceptor] = ballot
        lastVoteBallot[acceptor] = ballot
        lastVoteValue[acceptor] = value
        messages.insert(Message.vote(ballot: ballot, acceptor: acceptor, value: value))
    }

    /// A value is chosen when a classic quorum voted in the same classic round.
    @Fair(.strong) @TLAName("ClassicDecide") @Action mutating func decideClassic() throws {
        let ballot = try #oneOf(classicBallots)
        let quorum = try #oneOf(quorums)
        let replies = quorumVotes(in: ballot, from: quorum)
        try #when(everyoneVoted(quorum, replies))
        let vote = try #oneOf(replies)
        decision = vote.value
    }

    // Upstream `PaxosTypeOK /\ cValue \in Values \union {none}`. The `Message` type proves that only P2a and P2b
    // records are sent, so the fields' domains are what remains to test.
    @TLAName("FastTypeOK") @Invariant var typeOK: Bool {
        messages.allSatisfy { message in
            switch message {
            case .proposal(let ballot, let value):
                return ballots.contains(ballot) && (values.contains(value) || value == .any)
            case .vote(let ballot, let acceptor, let value):
                return ballots.contains(ballot) && replicas.contains(acceptor) && values.contains(value)
            }
        }
            && undecidedOrValue.contains(decision)
            && Set(maxBallot.keys) == replicas && Set(lastVoteBallot.keys) == replicas && Set(lastVoteValue.keys) == replicas
            && replicas.allSatisfy { replica in ballots.contains(maxBallot[replica])
                && ballots.contains(lastVoteBallot[replica]) && undecidedOrValue.contains(lastVoteValue[replica]) }
            && undecidedOrValue.contains(coordinatorValue)
    }

    /// Only a value some acceptor voted for in a fast round can be learnt.
    @TLAName("FastNontriviality") @Invariant var nontriviality: Bool {
        decision == .none || votes.contains { vote in vote.value == decision && fastBallots.contains(vote.ballot) }
    }

    /// Once a value is learnt, it never changes.
    @TLAName("PaxosConsistency") @Temporal var consistency: TemporalProperty {
        .alwaysStep(on: decision) { before, _ in before == .none }
    }

    @Symmetry var paxosSymmetry: (Set<Value>, Set<Replica>) { (values, replicas) }
}
