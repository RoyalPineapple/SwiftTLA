// Classic Paxos consensus with explicit 1c "value is safe" messages, written as message passing.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byzpaxos/PConProof.tla

import SwiftTLA
import SwiftTLAMacros

/// Acceptors answer 1a and 2a messages; the leader of each ballot sends 1a, 1c and 2a messages.
/// Every message ever sent stays in `msgs`. The invariants are the ones the published model checks:
/// the type invariant and the inductive invariant that relates the algorithm to `VoteProof`.
@TLAName("PConProof") @TLAModel
package struct PConProofModel {
    /// A proposed value, or upstream's `None` (`CHOOSE v : v \notin Value`) where an acceptor has not voted.
    /// SwiftTLA's native machines cannot hold an optional of a plain enum, so `None` is a case here.
    package enum Proposal: CaseIterable {
        @TLAName("v1") case one
        @TLAName("v2") case two
        @TLAName("None") case noValue
    }

    package enum Acceptor: CaseIterable {
        case a1, a2, a3
    }

    /// The five message kinds. Each exports as the upstream record, whose `type` field is the case's name.
    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("1a") case prepare(bal: Int)
        @TLAName("1b") case promise(acc: Acceptor, bal: Int, mbal: Int, mval: Proposal)
        @TLAName("1c") case safe(bal: Int, val: Proposal)
        @TLAName("2a") case propose(bal: Int, val: Proposal)
        @TLAName("2b") case vote(acc: Acceptor, bal: Int, val: Proposal)
    }

    /// The fields of a 1b message, which `ShowsSafeAt` reads.
    package struct Promise: Hashable, Sendable {
        package let acc: Acceptor
        package let bal: Int
        package let mbal: Int
        package let mval: Proposal
    }

    /// What a leader does in one step.
    package enum LeaderPhase: CaseIterable {
        case phase1a, phase1c, phase2a
    }

    @TLAName("Value") package let values: Set<Proposal>
    @TLAName("Acceptor") package let acceptors: Set<Acceptor>
    @TLAName("Quorum") package let quorums: Set<Set<Acceptor>>
    /// Upstream defines `Ballot == Nat`; the published configuration replaces it with a finite set.
    @TLAName("Ballot") package let ballots: Set<Int>

    private(set) package var maxBal: TotalMap<Acceptor, Int>
    private(set) package var maxVBal: TotalMap<Acceptor, Int>
    /// `.noValue` until the acceptor votes.
    private(set) package var maxVVal: TotalMap<Acceptor, Proposal>
    private(set) package var msgs: Set<Message> = []

    init(values: Set<Proposal>, acceptors: Set<Acceptor>, quorums: Set<Set<Acceptor>>, ballots: Set<Int>) {
        self.values = values
        self.acceptors = acceptors
        self.quorums = quorums
        self.ballots = ballots
        maxBal = TotalMap(keys: acceptors, repeating: -1)
        maxVBal = TotalMap(keys: acceptors, repeating: -1)
        maxVVal = TotalMap(keys: acceptors, repeating: .noValue)
    }

    // Upstream's BallotAssump (ballots and acceptors are disjoint) holds by their Swift types.
    @TLAName("QA") @Assumption var quorumsIntersect: Bool {
        quorums.allSatisfy { group in group.isSubset(of: acceptors) }
            && quorums.allSatisfy { first in quorums.allSatisfy { second in !first.intersection(second).isEmpty } }
    }

    var promises: Set<Promise> {
        Set(msgs.compactMap { m -> Promise? in
            if case let .promise(acc, bal, mbal, mval) = m { return Promise(acc: acc, bal: bal, mbal: mbal, mval: mval) }
            return nil
        })
    }

    /// The quorum's 1b messages for `ballot` show that `value` is safe there.
    func showsSafeAt(_ quorum: Set<Acceptor>, _ ballot: Int, _ value: Proposal) -> Bool {
        let replies = promises.filter { m in m.bal == ballot && quorum.contains(m.acc) }
        // Every 1c message carries the ballot of the leader that sent it.
        return quorum.allSatisfy { a in replies.contains { m in m.acc == a } }
            && (replies.allSatisfy { m in m.mbal == -1 } || ballots.contains { c in
                msgs.contains(.safe(bal: c, val: value)) && replies.allSatisfy { m in
                    c >= m.mbal && (c != m.mbal || m.mval == value)
                }
            })
    }

    // VoteProof's operators under the refinement mapping: a vote is a 2b message.
    func votedFor(_ a: Acceptor, _ ballot: Int, _ value: Proposal) -> Bool {
        msgs.contains(.vote(acc: a, bal: ballot, val: value))
    }

    func didNotVoteIn(_ a: Acceptor, _ ballot: Int) -> Bool {
        values.allSatisfy { v in !votedFor(a, ballot, v) }
    }

    /// No acceptor voted in any ballot strictly between `low` and `high`.
    func didNotVoteBetween(_ a: Acceptor, _ low: Int, _ high: Int) -> Bool {
        low + 1 >= high || ((low + 1)..<high).allSatisfy { b in didNotVoteIn(a, b) }
    }

    func safeAt(_ ballot: Int, _ value: Proposal) -> Bool {
        func safe(_ current: Int) -> Bool {
            current == 0 || quorums.contains { group in
                group.allSatisfy { a in maxBal[a] >= current }
                    && (-1..<current).contains { prior in
                        (prior == -1 || (safe(prior) && group.allSatisfy { a in
                            values.allSatisfy { w in !votedFor(a, prior, w) || w == value }
                        })) && group.allSatisfy { a in didNotVoteBetween(a, prior, current) }
                    }
            }
        }
        return safe(ballot)
    }

    @Action mutating func acceptor(@In(\Self.acceptors) acceptor: Acceptor) throws {
        let b = try #oneOf(ballots)
        if try #oneOf([true, false]) {
            // Phase1b
            try #when(b > maxBal[acceptor] && msgs.contains(.prepare(bal: b)))
            maxBal[acceptor] = b
            msgs.insert(.promise(acc: acceptor, bal: b, mbal: maxVBal[acceptor], mval: maxVVal[acceptor]))
        } else {
            // Phase2b: a leader sends 2a messages only for values in Value.
            try #when(b >= maxBal[acceptor])
            let v = try #oneOf(values)
            try #when(msgs.contains(.propose(bal: b, val: v)))
            maxBal[acceptor] = b
            maxVBal[acceptor] = b
            maxVVal[acceptor] = v
            msgs.insert(.vote(acc: acceptor, bal: b, val: v))
        }
    }

    @Action mutating func leader(@In(\Self.ballots) ballot: Int) throws {
        let phase = try #oneOf(LeaderPhase.allCases)
        switch phase {
        case .phase1a:
            msgs.insert(.prepare(bal: ballot))
        case .phase1c:
            let safeValues = try #oneOf(Set.all(subsetsOf: values))
            try #when(safeValues.allSatisfy { v in quorums.contains { q in showsSafeAt(q, ballot, v) } })
            msgs.formUnion(Set(safeValues.map { v in Message.safe(bal: ballot, val: v) }))
        case .phase2a:
            let v = try #oneOf(values)
            try #when(values.allSatisfy { w in !msgs.contains(.propose(bal: ballot, val: w)) })
            try #when(msgs.contains(.safe(bal: ballot, val: v)))
            msgs.insert(.propose(bal: ballot, val: v))
        }
    }

    func isBallot(_ b: Int) -> Bool { ballots.contains(b) }
    func isBallotOrNone(_ b: Int) -> Bool { b == -1 || ballots.contains(b) }
    func isValueOrNone(_ v: Proposal) -> Bool { v == .noValue || values.contains(v) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(maxBal.keys) == acceptors && Set(maxVBal.keys) == acceptors && Set(maxVVal.keys) == acceptors
            && acceptors.allSatisfy { a in
                isBallotOrNone(maxBal[a]) && isBallotOrNone(maxVBal[a]) && isValueOrNone(maxVVal[a])
            }
            && msgs.allSatisfy { m in
                switch m {
                case .prepare(let bal): isBallot(bal)
                case .promise(let acc, let bal, let mbal, let mval):
                    acceptors.contains(acc) && isBallot(bal) && isBallotOrNone(mbal) && isValueOrNone(mval)
                case .safe(let bal, let val): isBallot(bal) && values.contains(val)
                case .propose(let bal, let val): isBallot(bal) && values.contains(val)
                case .vote(let acc, let bal, let val): acceptors.contains(acc) && isBallot(bal) && values.contains(val)
                }
            }
    }

    @TLAName("PAccInv") @Invariant var acceptorInvariant: Bool {
        acceptors.allSatisfy { a in
            maxBal[a] >= maxVBal[a]
                && didNotVoteBetween(a, maxVBal[a], maxBal[a])
                && (maxVBal[a] == -1 || votedFor(a, maxVBal[a], maxVVal[a]))
        }
    }

    @TLAName("P1bInv") @Invariant var promiseInvariant: Bool {
        promises.allSatisfy { m in
            maxBal[m.acc] >= m.bal && m.bal > m.mbal && didNotVoteBetween(m.acc, m.mbal, m.bal)
        }
    }

    @TLAName("P1cInv") @Invariant var safeInvariant: Bool {
        msgs.allSatisfy { m in
            switch m {
            case .safe(let bal, let val): safeAt(bal, val)
            case .prepare, .promise, .propose, .vote: true
            }
        }
    }

    @TLAName("P2aInv") @Invariant var proposeInvariant: Bool {
        msgs.allSatisfy { m in
            switch m {
            case .propose(let bal, let val): msgs.contains(.safe(bal: bal, val: val))
            case .prepare, .promise, .safe, .vote: true
            }
        }
    }
}
