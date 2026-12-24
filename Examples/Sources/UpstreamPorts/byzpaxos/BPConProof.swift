// Byzantine Paxos consensus: PConProof's algorithm with fake acceptors that may send any message in their name.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byzpaxos/BPConProof.tla

import SwiftTLA
import SwiftTLAMacros

/// Good acceptors answer 1a messages, send 2av messages for values they know are safe, and vote once a Byzantine
/// quorum has sent 2av messages for a value. The leader of each ballot sends 1a and 1c messages. A fake acceptor
/// can send any 1b, 2av or 2b message that names it. Every message ever sent stays in `bmsgs`.
@TLAName("BPConProof") @TLAModel
package struct BPConProofModel {
    /// A proposed value, or upstream's `None` (`CHOOSE v : v \notin Value`) where an acceptor has not voted.
    /// SwiftTLA's native machines cannot hold an optional of a plain enum, so `None` is a case here.
    package enum Proposal: CaseIterable {
        @TLAName("v1") case one
        @TLAName("v2") case two
        @TLAName("None") case noValue
    }

    /// Upstream's `ByzAcceptor`: the good acceptors and the fake ones. The configuration says which are which.
    package enum Acceptor: CaseIterable {
        case a1, a2, a3, fa1
    }

    /// One `[val, bal]` entry of `2avSent`: the latest ballot in which an acceptor sent a 2av message for a value.
    package struct Report: Hashable, Sendable {
        package let val: Proposal
        package let bal: Int
    }

    /// The five message kinds. Each exports as the upstream record, whose `type` field is the case's name.
    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("1a") case prepare(bal: Int)
        @TLAName("1b") case promise(bal: Int, mbal: Int, mval: Proposal, m2av: Set<Report>, acc: Acceptor)
        @TLAName("1c") case safe(bal: Int, val: Proposal)
        @TLAName("2av") case endorse(bal: Int, val: Proposal, acc: Acceptor)
        @TLAName("2b") case vote(acc: Acceptor, bal: Int, val: Proposal)
    }

    /// The fields of a 1b message, which `KnowsSafeAt` and the invariants read.
    package struct Promise: Hashable, Sendable {
        package let bal: Int
        package let mbal: Int
        package let mval: Proposal
        package let m2av: Set<Report>
        package let acc: Acceptor
    }

    /// The fields of a 2av message.
    package struct Endorsement: Hashable, Sendable {
        package let bal: Int
        package let val: Proposal
        package let acc: Acceptor
    }

    /// What a good acceptor does in one step.
    package enum AcceptorPhase: CaseIterable {
        case phase1b, phase2av, phase2b, learnsSent
    }

    /// What a leader does in one step.
    package enum LeaderPhase: CaseIterable {
        case phase1a, phase1c
    }

    @TLAName("Value") package let values: Set<Proposal>
    @TLAName("Acceptor") package let acceptors: Set<Acceptor>
    @TLAName("FakeAcceptor") package let fakeAcceptors: Set<Acceptor>
    @TLAName("ByzQuorum") package let byzQuorums: Set<Set<Acceptor>>
    @TLAName("WeakQuorum") package let weakQuorums: Set<Set<Acceptor>>
    /// Upstream defines `Ballot == Nat`; the published configuration replaces it with a finite set.
    @TLAName("Ballot") package let ballots: Set<Int>

    private(set) package var maxBal: TotalMap<Acceptor, Int>
    private(set) package var maxVBal: TotalMap<Acceptor, Int>
    /// `.noValue` until the acceptor votes.
    private(set) package var maxVVal: TotalMap<Acceptor, Proposal>
    /// For each value, the latest ballot in which the acceptor sent a 2av message for it.
    @TLAName("2avSent") private(set) package var twoAVSent: TotalMap<Acceptor, Set<Report>>
    /// The 1b messages the acceptor has learned were sent.
    private(set) package var knowsSent: TotalMap<Acceptor, Set<Message>>
    private(set) package var bmsgs: Set<Message> = []

    init(values: Set<Proposal>, acceptors: Set<Acceptor>, fakeAcceptors: Set<Acceptor>, byzQuorums: Set<Set<Acceptor>>,
         weakQuorums: Set<Set<Acceptor>>, ballots: Set<Int>) {
        self.values = values
        self.acceptors = acceptors
        self.fakeAcceptors = fakeAcceptors
        self.byzQuorums = byzQuorums
        self.weakQuorums = weakQuorums
        self.ballots = ballots
        maxBal = TotalMap(keys: acceptors, repeating: -1)
        maxVBal = TotalMap(keys: acceptors, repeating: -1)
        maxVVal = TotalMap(keys: acceptors, repeating: .noValue)
        twoAVSent = TotalMap(keys: acceptors, repeating: [])
        knowsSent = TotalMap(keys: acceptors, repeating: [])
    }

    var byzAcceptors: Set<Acceptor> { acceptors.union(fakeAcceptors) }

    // Upstream's BallotAssump (ballots and acceptors are disjoint) holds by their Swift types.
    @TLAName("BQA") @Assumption var quorumsAreByzantine: Bool {
        acceptors.intersection(fakeAcceptors).isEmpty
            && byzQuorums.allSatisfy { q in q.isSubset(of: acceptors.union(fakeAcceptors)) }
            && byzQuorums.allSatisfy { q1 in byzQuorums.allSatisfy { q2 in !q1.intersection(q2).intersection(acceptors).isEmpty } }
            && weakQuorums.allSatisfy { q in q.isSubset(of: acceptors.union(fakeAcceptors)) && !q.intersection(acceptors).isEmpty }
    }

    @TLAName("BQLA") @Assumption var goodQuorumsExist: Bool {
        byzQuorums.contains { q in q.isSubset(of: acceptors) } && weakQuorums.contains { q in q.isSubset(of: acceptors) }
    }

    static func promises(_ messages: Set<Message>) -> Set<Promise> {
        Set(messages.compactMap { m -> Promise? in
            if case let .promise(bal, mbal, mval, m2av, acc) = m {
                return Promise(bal: bal, mbal: mbal, mval: mval, m2av: m2av, acc: acc)
            }
            return nil
        })
    }

    static func endorsements(_ messages: Set<Message>) -> Set<Endorsement> {
        Set(messages.compactMap { m -> Endorsement? in
            if case let .endorse(bal, val, acc) = m { return Endorsement(bal: bal, val: val, acc: acc) }
            return nil
        })
    }

    /// The acceptor has learned of 1b messages for `ballot` showing that `value` is safe there.
    func knowsSafeAt(_ acceptor: Acceptor, _ ballot: Int, _ value: Proposal) -> Bool {
        let known = Self.promises(knowsSent[acceptor]).filter { m in m.bal == ballot }
        return byzQuorums.contains { q in q.allSatisfy { a in known.contains { m in m.acc == a && m.mbal == -1 } } }
            || (0..<ballot).contains { c in
                byzQuorums.contains { q in
                    q.allSatisfy { a in known.contains { m in m.acc == a && m.mbal <= c && (m.mbal != c || m.mval == value) } }
                } && weakQuorums.contains { q in
                    q.allSatisfy { a in known.contains { m in m.acc == a && m.m2av.contains { r in r.bal >= c && r.val == value } } }
                }
            }
    }

    @Action mutating func acceptor(@In(\Self.acceptors) acceptor: Acceptor) throws {
        let b = try #oneOf(ballots)
        let phase = try #oneOf(AcceptorPhase.allCases)
        switch phase {
        case .phase1b:
            try #when(b > maxBal[acceptor] && bmsgs.contains(.prepare(bal: b)))
            maxBal[acceptor] = b
            bmsgs.insert(.promise(bal: b, mbal: maxVBal[acceptor], mval: maxVVal[acceptor], m2av: twoAVSent[acceptor],
                                  acc: acceptor))
        case .phase2av:
            try #when(maxBal[acceptor] <= b && twoAVSent[acceptor].allSatisfy { r in r.bal < b })
            // A 1c message comes only from a leader, which sends it for a value in Value.
            let v = try #oneOf(values)
            try #when(bmsgs.contains(.safe(bal: b, val: v)) && knowsSafeAt(acceptor, b, v))
            bmsgs.insert(.endorse(bal: b, val: v, acc: acceptor))
            twoAVSent[acceptor] = twoAVSent[acceptor].filter { r in r.val != v }.union([Report(val: v, bal: b)])
            maxBal[acceptor] = b
        case .phase2b:
            try #when(maxBal[acceptor] <= b)
            let v = try #oneOf(values)
            try #when(byzQuorums.contains { q in q.allSatisfy { a in bmsgs.contains(.endorse(bal: b, val: v, acc: a)) } })
            bmsgs.insert(.vote(acc: acceptor, bal: b, val: v))
            maxVVal[acceptor] = v
            maxBal[acceptor] = b
            maxVBal[acceptor] = b
        case .learnsSent:
            let sent = bmsgs.filter { m in
                switch m {
                case .promise(let bal, _, _, _, _): bal == b
                case .prepare, .safe, .endorse, .vote: false
                }
            }
            let learned = try #oneOf(Set.all(subsetsOf: sent))
            knowsSent[acceptor] = knowsSent[acceptor].union(learned)
        }
    }

    @Action mutating func leader(@In(\Self.ballots) ballot: Int) throws {
        let phase = try #oneOf(LeaderPhase.allCases)
        switch phase {
        case .phase1a:
            bmsgs.insert(.prepare(bal: ballot))
        case .phase1c:
            let safeValues = try #oneOf(Set.all(subsetsOf: values))
            bmsgs.formUnion(Set(safeValues.map { v in Message.safe(bal: ballot, val: v) }))
        }
    }

    /// Every 1b, 2av and 2b message that names `fake`: 2,316 messages in the published configuration.
    /// The 1b messages are built one product at a time, because a helper nests at most two loops.
    func forgeries(_ fake: Acceptor) -> Set<Message> {
        let reports = Set(ballots.flatMap { b in values.map { v in Report(val: v, bal: b) } })
        let ballotPairs = Set(ballots.flatMap { b in
            ballots.union([-1]).map { mbal in Promise(bal: b, mbal: mbal, mval: .noValue, m2av: [], acc: fake) }
        })
        let headers = Set(ballotPairs.flatMap { p in
            values.union([.noValue]).map { mval in Promise(bal: p.bal, mbal: p.mbal, mval: mval, m2av: [], acc: fake) }
        })
        let promises = Set(headers.flatMap { h in
            Set.all(subsetsOf: reports).map { m2av in Message.promise(bal: h.bal, mbal: h.mbal, mval: h.mval, m2av: m2av, acc: fake) }
        })
        let endorsements = Set(ballots.flatMap { b in values.map { v in Message.endorse(bal: b, val: v, acc: fake) } })
        let votes = Set(ballots.flatMap { b in values.map { v in Message.vote(acc: fake, bal: b, val: v) } })
        return promises.union(endorsements).union(votes)
    }

    @TLAName("facceptor") @Action mutating func fakeAcceptor(@In(\Self.fakeAcceptors) fake: Acceptor) throws {
        let forged = try #oneOf(forgeries(fake))
        bmsgs.insert(forged)
    }

    // MARK: Invariant

    func isBallotOrNone(_ b: Int) -> Bool { b == -1 || ballots.contains(b) }
    func isValueOrNone(_ v: Proposal) -> Bool { v == .noValue || values.contains(v) }
    func isReport(_ r: Report) -> Bool { values.contains(r.val) && ballots.contains(r.bal) }

    /// The 1b message `m` is in upstream's `1bMessage`.
    func isPromiseMessage(_ m: Promise) -> Bool {
        ballots.contains(m.bal) && isBallotOrNone(m.mbal) && isValueOrNone(m.mval) && m.m2av.allSatisfy { r in isReport(r) }
            && byzAcceptors.contains(m.acc)
    }

    /// `[type |-> "1c", bal |-> bal, val |-> val] \in msgs`: only the 1c part of PConProof's `msgs` holds 1c messages.
    func isKnownSafe(_ bal: Int, _ val: Proposal) -> Bool {
        bmsgs.contains(.safe(bal: bal, val: val)) && acceptors.contains { a in knowsSafeAt(a, bal, val) }
    }

    var typeOK: Bool {
        acceptors.allSatisfy { a in
            isBallotOrNone(maxBal[a]) && twoAVSent[a].allSatisfy { r in isReport(r) } && isBallotOrNone(maxVBal[a])
                && isValueOrNone(maxVVal[a])
                && knowsSent[a].allSatisfy { m in
                    switch m {
                    case .promise(let bal, let mbal, let mval, let m2av, let acc):
                        isPromiseMessage(Promise(bal: bal, mbal: mbal, mval: mval, m2av: m2av, acc: acc))
                    case .prepare, .safe, .endorse, .vote: false
                    }
                }
        } && bmsgs.allSatisfy { m in
            switch m {
            case .prepare(let bal): ballots.contains(bal)
            case .promise(let bal, let mbal, let mval, let m2av, let acc):
                isPromiseMessage(Promise(bal: bal, mbal: mbal, mval: mval, m2av: m2av, acc: acc))
            case .safe(let bal, let val): ballots.contains(bal) && values.contains(val)
            case .endorse(let bal, let val, let acc): ballots.contains(bal) && values.contains(val) && byzAcceptors.contains(acc)
            case .vote(let acc, let bal, let val): byzAcceptors.contains(acc) && ballots.contains(bal) && values.contains(val)
            }
        }
    }

    /// A good acceptor's 1b message reports only 2av messages whose 1c message is in `msgs`.
    var promisesReportKnownSafe: Bool {
        Self.promises(bmsgs).allSatisfy { m in !acceptors.contains(m.acc) || m.m2av.allSatisfy { r in isKnownSafe(r.bal, r.val) } }
    }

    /// A good acceptor sends one 1b message per ballot.
    func onePromisePerBallot(_ sent: Set<Promise>) -> Bool {
        sent.allSatisfy { m1 in
            !acceptors.contains(m1.acc) || sent.allSatisfy { m2 in m2.acc != m1.acc || m2.bal != m1.bal || m2 == m1 }
        }
    }

    /// A good acceptor sends one 2av message per ballot.
    func oneEndorsementPerBallot(_ sent: Set<Endorsement>) -> Bool {
        sent.allSatisfy { m1 in
            !acceptors.contains(m1.acc) || sent.allSatisfy { m2 in m2.acc != m1.acc || m2.bal != m1.bal || m2 == m1 }
        }
    }

    /// `2avSent` records each good acceptor's 2av messages.
    var endorsementsRecorded: Bool {
        Self.endorsements(bmsgs).allSatisfy { m in
            !acceptors.contains(m.acc) || twoAVSent[m.acc].contains { r in r.val == m.val && r.bal >= m.bal }
        }
    }

    /// A good acceptor sends a 2av message only for a value whose 1c message is in `msgs`.
    var endorsementsKnownSafe: Bool {
        Self.endorsements(bmsgs).allSatisfy { m in !acceptors.contains(m.acc) || isKnownSafe(m.bal, m.val) }
    }

    /// No good acceptor's 1b, 2av or 2b message is for a ballot above its `maxBal`.
    var ballotsBelowMaxBal: Bool {
        bmsgs.allSatisfy { m in
            switch m {
            case .promise(let bal, _, _, _, let acc), .endorse(let bal, _, let acc), .vote(let acc, let bal, _):
                !acceptors.contains(acc) || bal <= maxBal[acc]
            case .prepare, .safe: true
            }
        }
    }

    var reportsKnownSafe: Bool {
        acceptors.allSatisfy { a in twoAVSent[a].allSatisfy { r in r.bal <= maxBal[a] && isKnownSafe(r.bal, r.val) } }
    }

    var knowsOnlySentPromises: Bool {
        acceptors.allSatisfy { a in
            knowsSent[a].isSubset(of: bmsgs) && knowsSent[a].allSatisfy { m in
                switch m {
                case .promise: true
                case .prepare, .safe, .endorse, .vote: false
                }
            }
        }
    }

    /// Upstream's `Inv`. Its `bmsgsFinite` conjunct holds for every state the checker reaches.
    @TLAName("Inv") @Invariant var invariant: Bool {
        typeOK && promisesReportKnownSafe && onePromisePerBallot(Self.promises(bmsgs)) && ballotsBelowMaxBal
            && oneEndorsementPerBallot(Self.endorsements(bmsgs))
            && endorsementsRecorded && endorsementsKnownSafe && reportsKnownSafe && knowsOnlySentPromises
    }
}
