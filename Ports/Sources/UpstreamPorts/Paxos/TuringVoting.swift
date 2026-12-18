// Acceptors raise ballots and vote under quorum rules that preserve agreement.
// The two published Voting configurations share these actions, with different ballot bounds and symmetry.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Paxos/MCVoting.tla
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/PaxosHowToWinATuringAward/Voting.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "TuringVoting")
package struct TuringVotingModel {
    package enum Member: CaseIterable { case a1, a2, a3 }
    package enum Choice: CaseIterable { case v1, v2 }

    @TLAName("MaxBallot") @TLADomain(Set([1, 2])) package let maxBallot: Int
    @TLADomain(Set<Set<Member>>([[.a1, .a2, .a3], [.a1]])) package let acceptors: Set<Member>
    @TLADomain(Set<Set<Choice>>([[.v1, .v2], [.v1]])) package let values: Set<Choice>
    @TLADomain(Set<Set<Set<Member>>>([[[.a1, .a2], [.a1, .a3], [.a2, .a3]], [[.a1]]]))
    package let quorums: Set<Set<Member>>

    private(set) package var votes: [Member: Set<Pair<Int, Choice>>]
    private(set) package var maxBal: [Member: Int]

    var ballots: ClosedRange<Int> { 0...maxBallot }

    init(maxBallot: Int, acceptors: Set<Member>, values: Set<Choice>, quorums: Set<Set<Member>>) {
        self.maxBallot = maxBallot
        self.acceptors = acceptors
        self.values = values
        self.quorums = quorums
        votes = Dictionary(uniqueKeysWithValues: acceptors.map { a in (a, Set<Pair<Int, Choice>>()) })
        maxBal = Dictionary(uniqueKeysWithValues: acceptors.map { a in (a, -1) })
    }

    @TLAName("IncreaseMaxBal") @Action mutating func increase(@In(\Self.acceptors) a: Member, @In(\Self.ballots) b: Int) throws {
        try require(b > maxBal[a]!)
        maxBal[a] = b
    }

    @TLAName("VoteFor") @Action mutating func vote(@In(\Self.acceptors) a: Member, @In(\Self.ballots) b: Int, @In(\Self.values) v: Choice) throws {
        try require(maxBal[a]! <= b)
        try require(!votes[a]!.contains { vote in vote.first == b })
        try require(acceptors.allSatisfy { other in
            other == a || votes[other]!.allSatisfy { prior in prior.first != b || prior.second == v }
        })
        let quorum = try oneOf(quorums)
        try require(quorum.allSatisfy { member in maxBal[member]! >= b })
        let priorBallots = (-1...(b - 1)).filter { c in
            c == -1 || quorum.contains { member in votes[member]!.contains(Pair(first: c, second: v)) }
        }
        let observedBallots = Set(quorum.flatMap { member in votes[member]!.map { prior in prior.first } })
        try require(priorBallots.contains { c in !observedBallots.contains { prior in c < prior && prior < b } })
        votes[a]!.insert(Pair(first: b, second: v))
        maxBal[a] = b
    }

    var typeOK: Bool {
        Set(votes.keys) == acceptors && Set(maxBal.keys) == acceptors && acceptors.allSatisfy { a in
            (-1...maxBallot).contains(maxBal[a]!)
                && votes[a]!.allSatisfy { prior in ballots.contains(prior.first) && values.contains(prior.second) }
        }
    }

    var votesSafe: Bool {
        acceptors.allSatisfy { a in votes[a]!.allSatisfy { prior in
            (0..<prior.first).allSatisfy { c in quorums.contains { quorum in quorum.allSatisfy { member in
                votes[member]!.contains(Pair(first: c, second: prior.second))
                    || (maxBal[member]! > c && !votes[member]!.contains { vote in vote.first == c })
            } } }
        } }
    }

    var oneValuePerBallot: Bool {
        ballots.allSatisfy { b in values.filter { v in
            acceptors.contains { a in votes[a]!.contains(Pair(first: b, second: v)) }
        }.count <= 1 }
    }

    @TLAName("Inv") @Invariant var invariant: Bool { typeOK && votesSafe && oneValuePerBallot }

    var chosen: Set<Choice> {
        values.filter { v in ballots.contains { b in quorums.contains { quorum in quorum.allSatisfy { a in
            votes[a]!.contains(Pair(first: b, second: v))
        } } } }
    }

    @TLAName("prop_156180051387248000") @Refinement
    var consensus: (configuration: TuringConsensusModel.Configuration, state: TuringConsensusModel.State) {
        (configuration: .init(choices: SwiftTLA.formalProjection(values)), state: .init(chosen: SwiftTLA.formalProjection(chosen)))
    }

    @TLAName("ConsensusSpecBar") @Refinement(behavior: .initialAndNext)
    var consensusSteps: (configuration: TuringConsensusModel.Configuration, state: TuringConsensusModel.State) {
        (configuration: .init(choices: SwiftTLA.formalProjection(values)), state: .init(chosen: SwiftTLA.formalProjection(chosen)))
    }

    @Symmetry var ballotSymmetry: (Set<Member>, Set<Choice>) { (acceptors, values) }
}

package enum TuringVotingChecks {
    package typealias Run = TuringVotingModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     configuration: .init(maxBallot: 2, acceptors: [.a1, .a2, .a3], values: [.v1, .v2], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
                     checking: [.Inv, .prop_156180051387248000],
                     deadlock: nil)
        }
    }

    package static var mcVoting: Run {
        get throws {
            try .run("MCVoting",
                     configuration: .init(maxBallot: 1, acceptors: [.a1, .a2, .a3], values: [.v1, .v2], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
                     checking: [.Inv, .ConsensusSpecBar],
                     deadlock: nil,
                     symmetry: .ballotSymmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [published, mcVoting] } }
}
