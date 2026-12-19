// Replicas collect promises and accept a value once a quorum has voted for it.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SimplifiedFastPaxos/Paxos.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("Paxos") @TLAModel
package struct SimplifiedPaxosModel {
    package enum Replica: CaseIterable {
        case r1, r2, r3, r4
    }
    package enum Value: CaseIterable {
        case v1, v2, v3, none, any
        package static let defaultValue = Self.none
    }
    package enum MessageKind: String, CaseIterable {
        case prepare = "P1a", promise = "P1b", proposal = "P2a", vote = "P2b"
    }
    package struct Prepare: Hashable, Sendable {
        package let type: MessageKind
        package let ballot: Int
    }
    package struct Promise: Hashable, Sendable {
        package let type: MessageKind
        package let ballot: Int
        package let acceptor: Replica
        package let maxVBallot: Int
        package let maxValue: Value
    }
    package struct Proposal: Hashable, Sendable {
        package let type: MessageKind
        package let ballot: Int
        package let value: Value
    }
    package struct Vote: Hashable, Sendable {
        package let type: MessageKind
        package let ballot: Int
        package let acceptor: Replica
        package let value: Value
    }
    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("P1a") case prepare(ballot: Int)
        @TLAName("P1b") case promise(ballot: Int, acceptor: Replica, maxVBallot: Int, maxValue: Value)
        @TLAName("P2a") case proposal(ballot: Int, value: Value)
        @TLAName("P2b") case vote(ballot: Int, acceptor: Replica, value: Value)
    }
    package let replicas: Set<Replica>
    package let values: Set<Value>
    package let quorums: Set<Set<Replica>>

    private(set) package var messages: Set<Message> = []
    private(set) package var decision: Value = .none
    private(set) package var maxBallot: TotalMap<Replica, Int>
    @TLAName("maxVBallot") private(set) package var lastVoteBallot: TotalMap<Replica, Int>
    @TLAName("maxValue") private(set) package var lastVoteValue: TotalMap<Replica, Value>

    static let ballots = 0...2
    var prepares: Set<Prepare> {
        Set(messages.compactMap { message -> Prepare? in
            if case let .prepare(ballot) = message { return Prepare(type: .prepare, ballot: ballot) }
            return nil
        })
    }
    var promises: Set<Promise> {
        Set(messages.compactMap { message -> Promise? in
            if case let .promise(ballot, acceptor, maxVBallot, maxValue) = message {
                return Promise(type: .promise, ballot: ballot, acceptor: acceptor, maxVBallot: maxVBallot, maxValue: maxValue)
            }
            return nil
        })
    }
    var proposals: Set<Proposal> {
        Set(messages.compactMap { message -> Proposal? in
            if case let .proposal(ballot, value) = message { return Proposal(type: .proposal, ballot: ballot, value: value) }
            return nil
        })
    }
    var votes: Set<Vote> {
        Set(messages.compactMap { message -> Vote? in
            if case let .vote(ballot, acceptor, value) = message {
                return Vote(type: .vote, ballot: ballot, acceptor: acceptor, value: value)
            }
            return nil
        })
    }
    var undecidedOrValue: Set<Value> { values.union([Value.none]) }
    var anyOrValue: Set<Value> { values.union([Value.any]) }

    init(replicas: Set<Replica>, values: Set<Value>, quorums: Set<Set<Replica>>) {
        self.replicas = replicas
        self.values = values
        self.quorums = quorums
        maxBallot = TotalMap(keys: replicas, repeating: 0)
        lastVoteBallot = TotalMap(keys: replicas, repeating: 0)
        lastVoteValue = TotalMap(keys: replicas, repeating: Value.none)
    }

    @Assumption var validValues: Bool { !values.contains(.any) && !values.contains(.none) }
    @Assumption var quorumMajorities: Bool {
        quorums.allSatisfy { quorum in quorum.isSubset(of: replicas) && replicas.count / 2 < quorum.count }
    }
    @Assumption var intersectingQuorums: Bool {
        quorums.allSatisfy { quorum in quorums.allSatisfy { other in !quorum.intersection(other).isEmpty } }
    }

    @TLAName("PaxosPrepare") @Action mutating func prepare() throws {
        let ballot = try #oneOf(1...2)
        messages.insert(Message.prepare(ballot: ballot))
    }

    @TLAName("PaxosPromise") @Action mutating func promise() throws {
        let acceptor = try #oneOf(replicas)
        let ballot = try #oneOf(Self.ballots)
        try #when(messages.contains(Message.prepare(ballot: ballot)))
        try #when(maxBallot[acceptor] < ballot)
        maxBallot[acceptor] = ballot
        messages.insert(Message.promise(ballot: ballot, acceptor: acceptor,
            maxVBallot: lastVoteBallot[acceptor], maxValue: lastVoteValue[acceptor]))
    }

    @TLAName("PaxosAccept") @Action mutating func accept() throws {
        let ballot = try #oneOf(Self.ballots)
        let quorum = try #oneOf(quorums)
        try #when(!proposals.contains { proposal in proposal.ballot == ballot })
        let replies = promises.filter { reply in reply.ballot == ballot && quorum.contains(reply.acceptor) }
        try #when(quorum.allSatisfy { acceptor in replies.contains { reply in reply.acceptor == acceptor } })
        let value = try #oneOf(values)
        try #when(replies.allSatisfy { reply in reply.maxValue == .none }
            || #choose(from: replies) { reply in replies.allSatisfy { other in other.maxVBallot <= reply.maxVBallot } }.maxValue == value)
        messages.insert(Message.proposal(ballot: ballot, value: value))
    }

    @TLAName("PaxosAccepted") @Action mutating func accepted() throws {
        let acceptor = try #oneOf(replicas)
        let ballot = try #oneOf(Self.ballots)
        let value = try #oneOf(values)
        try #when(messages.contains(Message.proposal(ballot: ballot, value: value)))
        try #when(maxBallot[acceptor] <= ballot)
        maxBallot[acceptor] = ballot
        lastVoteBallot[acceptor] = ballot
        lastVoteValue[acceptor] = value
        messages.insert(Message.vote(ballot: ballot, acceptor: acceptor, value: value))
    }

    @Fair(.strong) @TLAName("PaxosDecide") @Action mutating func decide() throws {
        let ballot = try #oneOf(Self.ballots)
        let quorum = try #oneOf(quorums)
        let replies = votes.filter { vote in vote.ballot == ballot && quorum.contains(vote.acceptor) }
        try #when(quorum.allSatisfy { acceptor in replies.contains { vote in vote.acceptor == acceptor } })
        let value = try #oneOf(values)
        try #when(replies.contains { vote in vote.value == value })
        decision = value
    }

    var typedPrepares: Bool {
        prepares.allSatisfy { message in message.type == .prepare && Self.ballots.contains(message.ballot) && message.ballot != 0 }
    }
    var typedPromises: Bool {
        promises.allSatisfy { message in message.type == .promise && replicas.contains(message.acceptor)
            && Self.ballots.contains(message.ballot) && Self.ballots.contains(message.maxVBallot) && undecidedOrValue.contains(message.maxValue) }
    }
    var typedProposals: Bool {
        proposals.allSatisfy { message in message.type == .proposal && Self.ballots.contains(message.ballot) && anyOrValue.contains(message.value) }
    }
    var typedVotes: Bool {
        votes.allSatisfy { message in message.type == .vote && Self.ballots.contains(message.ballot)
            && replicas.contains(message.acceptor) && values.contains(message.value) }
    }

    @TLAName("PaxosTypeOK") @Invariant var typeOK: Bool {
        messages.count == prepares.count + promises.count + proposals.count + votes.count
            && typedPrepares && typedPromises && typedProposals && typedVotes && undecidedOrValue.contains(decision)
            && Set(maxBallot.keys) == replicas && Set(lastVoteBallot.keys) == replicas && Set(lastVoteValue.keys) == replicas
            && replicas.allSatisfy { replica in Self.ballots.contains(maxBallot[replica])
                && Self.ballots.contains(lastVoteBallot[replica]) && undecidedOrValue.contains(lastVoteValue[replica]) }
    }

    @TLAName("PaxosNontriviality") @Invariant var nontriviality: Bool {
        (decision == .none || proposals.contains { message in message.value == decision })
            && promises.allSatisfy { message in
                (values.contains(message.maxValue) || message.maxVBallot == 0) && (message.maxValue == .none || message.maxVBallot > 0)
            }
    }

    @TLAName("PaxosConsistency") @Temporal var consistency: TemporalProperty {
        .alwaysStep(on: decision) { before, _ in before == .none }
    }

    @Symmetry var paxosSymmetry: (Set<Value>, Set<Replica>) { (values, replicas) }
}

package enum SimplifiedPaxosChecks {
    package typealias Run = SimplifiedPaxosModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            .run("published",
                     configuration: .init(replicas: [.r1, .r2, .r3, .r4], values: [.v1, .v2, .v3], quorums: [[.r1, .r2, .r3], [.r1, .r2, .r4], [.r1, .r3, .r4], [.r2, .r3, .r4]]),
                     checking: [.PaxosTypeOK, .PaxosNontriviality, .PaxosConsistency])
        }
    }

    package static var symmetricSafety: Run {
        get throws {
            .run("symmetricSafety",
                     configuration: .init(replicas: [.r1, .r2, .r3, .r4], values: [.v1, .v2, .v3], quorums: [[.r1, .r2, .r3], [.r1, .r2, .r4], [.r1, .r3, .r4], [.r2, .r3, .r4]]),
                     checking: [.PaxosTypeOK, .PaxosNontriviality],
                     symmetry: .paxosSymmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [published, symmetricSafety] } }
}
