// Paxos processes exchange prepares, promises, proposals, and acceptances to agree on a value.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Paxos/MCPaxos.tla
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/PaxosHowToWinATuringAward/Paxos.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("TuringPaxos") @TLAModel
package struct TuringPaxosModel {
    package enum Atom: CaseIterable {
        case a1, a2, a3, v1, v2
        @TLAName("None") case none
        package static var defaultValue: Self { .none }
    }
    /// The four message kinds. Each exports as the upstream record, whose `type` field is the case's name.
    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("1a") case prepare(bal: Int)
        @TLAName("1b") case promise(acc: Atom, bal: Int, mbal: Int, mval: Atom)
        @TLAName("2a") case propose(bal: Int, val: Atom)
        @TLAName("2b") case accept(acc: Atom, bal: Int, val: Atom)
    }
    package struct Prepare: Hashable, Sendable {
        package let bal: Int
    }
    package struct Promise: Hashable, Sendable {
        package let acc: Atom
        package let bal: Int
        package let mbal: Int
        package let mval: Atom
    }
    package struct Propose: Hashable, Sendable {
        package let bal: Int
        package let val: Atom
    }
    package struct Accept: Hashable, Sendable {
        package let acc: Atom
        package let bal: Int
        package let val: Atom
    }
    /// Upstream `<<b, v>>`: a vote for `value` in ballot `ballot`.
    package struct Vote: Hashable, Sendable {
        package let ballot: Int
        package let value: Atom
    }
    @TLAName("MaxBallot") package let maxBallot: Int
    package let values: Set<Atom>
    package let acceptors: Set<Atom>
    package let quorums: Set<Set<Atom>>
    @TLAName("None") package let none: Atom

    private(set) package var maxBal: TotalMap<Atom, Int>
    private(set) package var maxVBal: TotalMap<Atom, Int>
    private(set) package var maxVal: TotalMap<Atom, Atom>
    private(set) package var msgs: Set<Message> = []

    init(maxBallot: Int, values: Set<Atom>, acceptors: Set<Atom>, quorums: Set<Set<Atom>>, none: Atom) {
        self.maxBallot = maxBallot
        self.values = values
        self.acceptors = acceptors
        self.quorums = quorums
        self.none = none
        maxBal = TotalMap(keys: acceptors, repeating: -1)
        maxVBal = TotalMap(keys: acceptors, repeating: -1)
        maxVal = TotalMap(keys: acceptors, repeating: none)
    }

    var ballots: ClosedRange<Int> { 0...maxBallot }
    var previousBallots: ClosedRange<Int> { -1...maxBallot }
    var previousValues: Set<Atom> { values.union([none]) }

    var prepares: Set<Prepare> {
        Set(msgs.compactMap { m -> Prepare? in
            if case let .prepare(bal) = m { return Prepare(bal: bal) }
            return nil
        })
    }

    var promises: Set<Promise> {
        Set(msgs.compactMap { m -> Promise? in
            if case let .promise(acc, bal, mbal, mval) = m { return Promise(acc: acc, bal: bal, mbal: mbal, mval: mval) }
            return nil
        })
    }

    var proposals: Set<Propose> {
        Set(msgs.compactMap { m -> Propose? in
            if case let .propose(bal, val) = m { return Propose(bal: bal, val: val) }
            return nil
        })
    }

    var accepts: Set<Accept> {
        Set(msgs.compactMap { m -> Accept? in
            if case let .accept(acc, bal, val) = m { return Accept(acc: acc, bal: bal, val: val) }
            return nil
        })
    }

    @TLAName("Phase1a") @Action mutating func prepare(@In(\Self.ballots) b: Int) {
        msgs.insert(.prepare(bal: b))
    }

    @TLAName("Phase1b") @Action mutating func promise(@In(\Self.acceptors) a: Atom) throws {
        let b = try #oneOf(ballots)
        try #when(msgs.contains(.prepare(bal: b)))
        try #when(b > maxBal[a])
        msgs.insert(.promise(acc: a, bal: b, mbal: maxVBal[a], mval: maxVal[a]))
        maxBal[a] = b
    }

    @TLAName("Phase2a") @Action mutating func propose(@In(\Self.ballots) b: Int, @In(\Self.values) v: Atom) throws {
        try #when(!proposals.contains { m in m.bal == b })
        let quorum = try #oneOf(quorums)
        let replies = promises.filter { m in m.bal == b && quorum.contains(m.acc) }
        let voted = replies.filter { m in m.mbal >= 0 }
        try #when(quorum.allSatisfy { a in replies.contains { m in m.acc == a } })
        try #when(voted.isEmpty || voted.contains { m in m.mval == v && voted.allSatisfy { other in m.mbal >= other.mbal } })
        msgs.insert(.propose(bal: b, val: v))
    }

    @TLAName("Phase2b") @Action mutating func accept(@In(\Self.acceptors) a: Atom) throws {
        let b = try #oneOf(ballots)
        let v = try #oneOf(values)
        try #when(msgs.contains(.propose(bal: b, val: v)))
        try #when(b >= maxBal[a])
        maxBal[a] = b
        maxVBal[a] = b
        maxVal[a] = v
        msgs.insert(.accept(acc: a, bal: b, val: v))
    }

    static func votingRecords(_ acceptors: Set<Atom>, _ accepts: Set<Accept>) -> TotalMap<Atom, Set<Vote>> {
        TotalMap(keys: acceptors) { a in
            Set(accepts.filter { m in m.acc == a }.map { m in Vote(ballot: m.bal, value: m.val) })
        }
    }

    var votes: TotalMap<Atom, Set<Vote>> { Self.votingRecords(acceptors, accepts) }

    var consistentMax: Bool {
        acceptors.allSatisfy { a in
            maxBal[a] >= maxVBal[a] && (maxVBal[a] == -1 ? maxVal[a] == none
                : votes[a].contains(Vote(ballot: maxVBal[a], value: maxVal[a])))
        }
    }

    var validPromises: Bool {
        promises.allSatisfy { m in
            maxBal[m.acc] >= m.bal && (m.mbal < 0 || votes[m.acc].contains(Vote(ballot: m.mbal, value: m.mval)))
        }
    }

    var safeProposals: Bool {
        proposals.allSatisfy { m in
            quorums.contains { quorum in
                quorum.allSatisfy { a in maxBal[a] >= m.bal }
                    && (-1..<m.bal).contains { c in
                        (c == -1 || quorum.contains { a in votes[a].contains(Vote(ballot: c, value: m.val)) })
                            && quorum.allSatisfy { a in
                                !votes[a].contains { vote in c < vote.ballot && vote.ballot < m.bal }
                            }
                    }
            }
        }
    }

    var consistentProposals: Bool {
        proposals.allSatisfy { m in proposals.allSatisfy { other in other.bal != m.bal || other.val == m.val } }
    }

    var acceptedProposals: Bool {
        accepts.allSatisfy { m in
            maxVBal[m.acc] >= m.bal && proposals.contains { proposal in proposal.bal == m.bal && proposal.val == m.val }
        }
    }

    var votingTypes: Bool {
        Set(votes.keys) == acceptors && Set(maxBal.keys) == acceptors && acceptors.allSatisfy { a in
            previousBallots.contains(maxBal[a])
                && votes[a].allSatisfy { vote in ballots.contains(vote.ballot) && values.contains(vote.value) }
        }
    }

    var votesSafe: Bool {
        acceptors.allSatisfy { a in
            votes[a].allSatisfy { vote in
                (0..<vote.ballot).allSatisfy { c in
                    quorums.contains { quorum in
                        quorum.allSatisfy { member in
                            votes[member].contains(Vote(ballot: c, value: vote.value))
                                || (maxBal[member] > c && !votes[member].contains { prior in prior.ballot == c })
                        }
                    }
                }
            }
        }
    }

    var oneValuePerBallot: Bool {
        ballots.allSatisfy { b in
            values.filter { v in acceptors.contains { a in votes[a].contains(Vote(ballot: b, value: v)) } }.count <= 1
        }
    }

    var wellTyped: Bool {
        Set(maxBal.keys) == acceptors && Set(maxVBal.keys) == acceptors && Set(maxVal.keys) == acceptors
            && acceptors.allSatisfy { a in
                previousBallots.contains(maxBal[a]) && previousBallots.contains(maxVBal[a]) && previousValues.contains(maxVal[a])
            }
            && prepares.count + promises.count + proposals.count + accepts.count == msgs.count
            && prepares.allSatisfy { m in ballots.contains(m.bal) }
            && promises.allSatisfy { m in
                ballots.contains(m.bal) && acceptors.contains(m.acc)
                    && previousBallots.contains(m.mbal) && previousValues.contains(m.mval)
            }
            && proposals.allSatisfy { m in ballots.contains(m.bal) && values.contains(m.val) }
            && accepts.allSatisfy { m in ballots.contains(m.bal) && acceptors.contains(m.acc) && values.contains(m.val) }
    }

    @TLAName("Inv1") @Invariant var typeOK: Bool { wellTyped }

    @TLAName("Inv2") @Invariant var publishedMax: Bool {
        acceptors.allSatisfy { a in
            maxVBal[a] == -1 ? maxVal[a] == none : votes[a].contains(Vote(ballot: maxVBal[a], value: maxVal[a]))
        }
    }

    @TLAName("Inv3") @Invariant var validProposals: Bool { validPromises && safeProposals && consistentProposals }
    @TLAName("Inv4") @Invariant var validVotes: Bool { votingTypes && votesSafe && oneValuePerBallot }

    @TLAName("Inv") @Invariant var invariant: Bool {
        wellTyped && consistentMax && validPromises && safeProposals && consistentProposals && acceptedProposals
    }

    @TLAName("prop_1560336937635612000") @Refinement
    var votingSpec: (configuration: TuringVotingModel.Configuration, state: TuringVotingModel.State) {
        get throws {
            (configuration: .init(maxBallot: maxBallot, acceptors: SwiftTLA.formalProjection(acceptors),
                                      values: SwiftTLA.formalProjection(values), quorums: SwiftTLA.formalProjection(quorums)),
             state: .init(votes: SwiftTLA.formalProjection(votes), maxBal: SwiftTLA.formalProjection(maxBal)))
        }
    }

    @TLAName("VotingSpecBar") @Refinement(behavior: .initialAndNext)
    var votingSpecBar: (configuration: TuringVotingModel.Configuration, state: TuringVotingModel.State) {
        get throws {
            (configuration: .init(maxBallot: maxBallot, acceptors: SwiftTLA.formalProjection(acceptors),
                                      values: SwiftTLA.formalProjection(values), quorums: SwiftTLA.formalProjection(quorums)),
             state: .init(votes: SwiftTLA.formalProjection(votes), maxBal: SwiftTLA.formalProjection(maxBal)))
        }
    }

    @Symmetry var memberSymmetry: (Set<Atom>, Set<Atom>) { (acceptors, values) }
}

package enum TuringPaxosChecks {
    package typealias Run = TuringPaxosModel.Machine.ValidationScenario

    package static var mcPaxos: Run {
        get throws {
            .run("MCPaxos",
                     configuration: .init(maxBallot: 1, values: [.v1], acceptors: [.a1], quorums: [[.a1]], none: .none),
                     checking: [.Inv1, .Inv2, .Inv3, .Inv4, .VotingSpecBar],
                     symmetry: .memberSymmetry)
        }
    }

    package static var tiny: Run {
        get throws {
            .run("tiny",
                     configuration: .init(maxBallot: 1, values: [.v1, .v2], acceptors: [.a1, .a2, .a3], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]], none: .none),
                     checking: [.Inv, .prop_1560336937635612000])
        }
    }

    package static var small: Run {
        get throws {
            .run("small",
                     configuration: .init(maxBallot: 2, values: [.v1, .v2], acceptors: [.a1, .a2, .a3], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]], none: .none),
                     checking: [.Inv, .prop_1560336937635612000])
        }
    }

    package static var scenarios: [Run] { get throws { try [mcPaxos, tiny, small] } }
}
