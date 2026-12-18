// Paxos processes exchange prepares, promises, proposals, and acceptances to agree on a value.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Paxos/MCPaxos.tla
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/PaxosHowToWinATuringAward/Paxos.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "TuringPaxos")
package struct TuringPaxosModel {
    package enum Atom: CaseIterable {
        case a1, a2, a3, v1, v2
        @TLAName("None") case none
        package static var defaultValue: Self { .none }
    }
    package struct Prepare: Hashable, Sendable {
        package let type: String
        package let bal: Int
    }
    package struct Promise: Hashable, Sendable {
        package let type: String
        package let acc: Atom
        package let bal: Int
        package let mbal: Int
        package let mval: Atom
    }
    package struct Propose: Hashable, Sendable {
        package let type: String
        package let bal: Int
        package let val: Atom
    }
    package struct Accept: Hashable, Sendable {
        package let type: String
        package let acc: Atom
        package let bal: Int
        package let val: Atom
    }
    package typealias PhaseOne = OneOf<Prepare, Promise>
    package typealias PhaseTwo = OneOf<Propose, Accept>
    package typealias Message = OneOf<PhaseOne, PhaseTwo>
    @TLAName("MaxBallot") @TLADomain(IntRange(1, through: 2)) package let maxBallot: Int
    @TLADomain(Set<Set<Atom>>([Set<Atom>([.v1, .v2]), Set<Atom>([.v1])])) package let values: Set<Atom>
    @TLADomain(Set<Set<Atom>>([Set<Atom>([.a1, .a2, .a3]), Set<Atom>([.a1])])) package let acceptors: Set<Atom>
    @TLADomain(Set<Set<Set<Atom>>>([
            Set<Set<Atom>>([[Atom.a1, Atom.a2], [Atom.a1, Atom.a3], [Atom.a2, Atom.a3]]), Set<Set<Atom>>([[Atom.a1]])
        ])) package let quorums: Set<Set<Atom>>
    @TLAName("None") @TLADomain(Set<Atom>([Atom.none])) package let none: Atom

    private(set) package var maxBal: [Atom: Int]
    private(set) package var maxVBal: [Atom: Int]
    private(set) package var maxVal: [Atom: Atom]
    private(set) package var msgs: Set<Message> = []

    init(maxBallot: Int, values: Set<Atom>, acceptors: Set<Atom>, quorums: Set<Set<Atom>>, none: Atom) {
        self.maxBallot = maxBallot
        self.values = values
        self.acceptors = acceptors
        self.quorums = quorums
        self.none = none
        maxBal = Dictionary(uniqueKeysWithValues: acceptors.map { a in (a, -1) })
        maxVBal = Dictionary(uniqueKeysWithValues: acceptors.map { a in (a, -1) })
        maxVal = Dictionary(uniqueKeysWithValues: acceptors.map { a in (a, none) })
    }

    var ballots: ClosedRange<Int> { 0...maxBallot }
    var previousBallots: ClosedRange<Int> { -1...maxBallot }
    var previousValues: Set<Atom> { values.union(Set([none])) }

    var prepares: Set<Prepare> {
        Set(msgs.filter { m in (m.firstValue != nil) && (m.firstValue!.firstValue != nil) }
            .map { m in m.firstValue!.firstValue! })
    }

    var promises: Set<Promise> {
        Set(msgs.filter { m in (m.firstValue != nil) && (m.firstValue!.secondValue != nil) }
            .map { m in m.firstValue!.secondValue! })
    }

    var proposals: Set<Propose> {
        Set(msgs.filter { m in (m.secondValue != nil) && (m.secondValue!.firstValue != nil) }
            .map { m in m.secondValue!.firstValue! })
    }

    var accepts: Set<Accept> {
        Set(msgs.filter { m in (m.secondValue != nil) && (m.secondValue!.secondValue != nil) }
            .map { m in m.secondValue!.secondValue! })
    }

    @TLAName("Phase1a") @Action mutating func prepare(@In(\Self.ballots) b: Int) {
        msgs.insert(Message.first(PhaseOne.first(Prepare(type: "1a", bal: b))))
    }

    @TLAName("Phase1b") @Action mutating func promise(@In(\Self.acceptors) a: Atom) throws {
        let b = try oneOf(ballots)
        try require(msgs.contains(Message.first(PhaseOne.first(Prepare(type: "1a", bal: b)))))
        try require(b > maxBal[a]!)
        msgs.insert(Message.first(PhaseOne.second(Promise(type: "1b", acc: a, bal: b, mbal: maxVBal[a]!, mval: maxVal[a]!))))
        maxBal[a] = b
    }

    @TLAName("Phase2a") @Action mutating func propose(@In(\Self.ballots) b: Int, @In(\Self.values) v: Atom) throws {
        try require(!proposals.contains { m in m.bal == b })
        let quorum = try oneOf(quorums)
        let replies = promises.filter { m in m.bal == b && quorum.contains(m.acc) }
        let voted = replies.filter { m in m.mbal >= 0 }
        try require(quorum.allSatisfy { a in replies.contains { m in m.acc == a } })
        try require(voted.isEmpty || voted.contains { m in m.mval == v && voted.allSatisfy { other in m.mbal >= other.mbal } })
        msgs.insert(Message.second(PhaseTwo.first(Propose(type: "2a", bal: b, val: v))))
    }

    @TLAName("Phase2b") @Action mutating func accept(@In(\Self.acceptors) a: Atom) throws {
        let b = try oneOf(ballots)
        let v = try oneOf(values)
        try require(msgs.contains(Message.second(PhaseTwo.first(Propose(type: "2a", bal: b, val: v)))))
        try require(b >= maxBal[a]!)
        maxBal[a] = b
        maxVBal[a] = b
        maxVal[a] = v
        msgs.insert(Message.second(PhaseTwo.second(Accept(type: "2b", acc: a, bal: b, val: v))))
    }

    static func votingRecords(_ acceptors: Set<Atom>, _ accepts: Set<Accept>) -> [Atom: Set<Pair<Int, Atom>>] {
        Dictionary(uniqueKeysWithValues: acceptors.map { a in
            (a, Set(accepts.filter { m in m.acc == a }.map { m in Pair(first: m.bal, second: m.val) }))
        })
    }

    var votes: [Atom: Set<Pair<Int, Atom>>] { Self.votingRecords(acceptors, accepts) }

    var consistentMax: Bool {
        acceptors.allSatisfy { a in
            maxBal[a]! >= maxVBal[a]! && (maxVBal[a]! == -1 ? maxVal[a]! == none
                : votes[a]!.contains(Pair(first: maxVBal[a]!, second: maxVal[a]!)))
        }
    }

    var validPromises: Bool {
        promises.allSatisfy { m in
            maxBal[m.acc]! >= m.bal && (m.mbal < 0 || votes[m.acc]!.contains(Pair(first: m.mbal, second: m.mval)))
        }
    }

    var safeProposals: Bool {
        proposals.allSatisfy { m in
            quorums.contains { quorum in
                quorum.allSatisfy { a in maxBal[a]! >= m.bal }
                    && (-1..<m.bal).contains { c in
                        (c == -1 || quorum.contains { a in votes[a]!.contains(Pair(first: c, second: m.val)) })
                            && quorum.allSatisfy { a in
                                !votes[a]!.contains { vote in c < vote.first && vote.first < m.bal }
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
            maxVBal[m.acc]! >= m.bal && proposals.contains { proposal in proposal.bal == m.bal && proposal.val == m.val }
        }
    }

    var votingTypes: Bool {
        Set(votes.keys) == acceptors && Set(maxBal.keys) == acceptors && acceptors.allSatisfy { a in
            previousBallots.contains(maxBal[a]!)
                && votes[a]!.allSatisfy { vote in ballots.contains(vote.first) && values.contains(vote.second) }
        }
    }

    var votesSafe: Bool {
        acceptors.allSatisfy { a in
            votes[a]!.allSatisfy { vote in
                (0..<vote.first).allSatisfy { c in
                    quorums.contains { quorum in
                        quorum.allSatisfy { member in
                            votes[member]!.contains(Pair(first: c, second: vote.second))
                                || (maxBal[member]! > c && !votes[member]!.contains { prior in prior.first == c })
                        }
                    }
                }
            }
        }
    }

    var oneValuePerBallot: Bool {
        ballots.allSatisfy { b in
            values.filter { v in acceptors.contains { a in votes[a]!.contains(Pair(first: b, second: v)) } }.count <= 1
        }
    }

    var wellTyped: Bool {
        Set(maxBal.keys) == acceptors && Set(maxVBal.keys) == acceptors && Set(maxVal.keys) == acceptors
            && acceptors.allSatisfy { a in
                previousBallots.contains(maxBal[a]!) && previousBallots.contains(maxVBal[a]!) && previousValues.contains(maxVal[a]!)
            }
            && prepares.count + promises.count + proposals.count + accepts.count == msgs.count
            && prepares.allSatisfy { m in m.type == "1a" && ballots.contains(m.bal) }
            && promises.allSatisfy { m in
                m.type == "1b" && ballots.contains(m.bal) && acceptors.contains(m.acc)
                    && previousBallots.contains(m.mbal) && previousValues.contains(m.mval)
            }
            && proposals.allSatisfy { m in m.type == "2a" && ballots.contains(m.bal) && values.contains(m.val) }
            && accepts.allSatisfy { m in m.type == "2b" && ballots.contains(m.bal) && acceptors.contains(m.acc) && values.contains(m.val) }
    }

    @TLAName("Inv1") @Invariant var typeOK: Bool { wellTyped }

    @TLAName("Inv2") @Invariant var publishedMax: Bool {
        acceptors.allSatisfy { a in
            maxVBal[a]! == -1 ? maxVal[a]! == none : votes[a]!.contains(Pair(first: maxVBal[a]!, second: maxVal[a]!))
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
            (configuration: try .init(maxBallot: maxBallot, acceptors: SwiftTLA.formalProjection(acceptors),
                                      values: SwiftTLA.formalProjection(values), quorums: SwiftTLA.formalProjection(quorums)),
             state: .init(votes: SwiftTLA.formalProjection(votes), maxBal: SwiftTLA.formalProjection(maxBal)))
        }
    }

    @TLAName("VotingSpecBar") @Refinement(behavior: .initialAndNext)
    var votingSpecBar: (configuration: TuringVotingModel.Configuration, state: TuringVotingModel.State) {
        get throws {
            (configuration: try .init(maxBallot: maxBallot, acceptors: SwiftTLA.formalProjection(acceptors),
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
            try .run("MCPaxos",
                     configuration: .init(maxBallot: 1, values: [.v1], acceptors: [.a1], quorums: [[.a1]], none: .none),
                     checking: [.Inv1, .Inv2, .Inv3, .Inv4, .VotingSpecBar],
                     symmetry: .memberSymmetry)
        }
    }

    package static var tiny: Run {
        get throws {
            try .run("tiny",
                     configuration: .init(maxBallot: 1, values: [.v1, .v2], acceptors: [.a1, .a2, .a3], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]], none: .none),
                     checking: [.Inv, .prop_1560336937635612000])
        }
    }

    package static var small: Run {
        get throws {
            try .run("small",
                     configuration: .init(maxBallot: 2, values: [.v1, .v2], acceptors: [.a1, .a2, .a3], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]], none: .none),
                     checking: [.Inv, .prop_1560336937635612000])
        }
    }

    package static var scenarios: [Run] { get throws { try [mcPaxos, tiny, small] } }
}
