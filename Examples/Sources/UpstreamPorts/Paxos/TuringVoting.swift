// Acceptors raise ballots and vote under quorum rules that preserve agreement.
// The two published Voting configurations share these actions, with different ballot bounds and symmetry.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Paxos/MCVoting.tla
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/PaxosHowToWinATuringAward/Voting.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("TuringVoting") @TLAModel
package struct TuringVotingModel {
    package enum Member: CaseIterable { case a1, a2, a3 }
    package enum Choice: CaseIterable { case v1, v2 }

    /// Upstream `<<b, v>>`: a vote for `value` in ballot `ballot`.
    package struct Vote: Hashable, Sendable {
        package let ballot: Int
        package let value: Choice
    }

    @TLAName("MaxBallot") package let maxBallot: Int
    package let acceptors: Set<Member>
    package let values: Set<Choice>
    package let quorums: Set<Set<Member>>

    private(set) package var votes: TotalMap<Member, Set<Vote>>
    private(set) package var maxBal: TotalMap<Member, Int>

    var ballots: ClosedRange<Int> { 0...maxBallot }

    init(maxBallot: Int, acceptors: Set<Member>, values: Set<Choice>, quorums: Set<Set<Member>>) {
        self.maxBallot = maxBallot
        self.acceptors = acceptors
        self.values = values
        self.quorums = quorums
        votes = TotalMap(keys: acceptors, repeating: Set<Vote>())
        maxBal = TotalMap(keys: acceptors, repeating: -1)
    }

    @TLAName("IncreaseMaxBal") @Action mutating func increase(@In(\Self.acceptors) a: Member, @In(\Self.ballots) b: Int) throws {
        try #when(b > maxBal[a])
        maxBal[a] = b
    }

    @TLAName("VoteFor") @Action mutating func vote(@In(\Self.acceptors) a: Member, @In(\Self.ballots) b: Int, @In(\Self.values) v: Choice) throws {
        try #when(maxBal[a] <= b)
        try #when(!votes[a].contains { vote in vote.ballot == b })
        try #when(acceptors.allSatisfy { other in
            other == a || votes[other].allSatisfy { prior in prior.ballot != b || prior.value == v }
        })
        let quorum = try #oneOf(quorums)
        try #when(quorum.allSatisfy { member in maxBal[member] >= b })
        let priorBallots = (-1...(b - 1)).filter { c in
            c == -1 || quorum.contains { member in votes[member].contains(Vote(ballot: c, value: v)) }
        }
        let observedBallots = Set(quorum.flatMap { member in votes[member].map { prior in prior.ballot } })
        try #when(priorBallots.contains { c in !observedBallots.contains { prior in c < prior && prior < b } })
        votes[a].insert(Vote(ballot: b, value: v))
        maxBal[a] = b
    }

    var typeOK: Bool {
        Set(votes.keys) == acceptors && Set(maxBal.keys) == acceptors && acceptors.allSatisfy { a in
            (-1...maxBallot).contains(maxBal[a])
                && votes[a].allSatisfy { prior in ballots.contains(prior.ballot) && values.contains(prior.value) }
        }
    }

    var votesSafe: Bool {
        acceptors.allSatisfy { a in votes[a].allSatisfy { prior in
            (0..<prior.ballot).allSatisfy { c in quorums.contains { quorum in quorum.allSatisfy { member in
                votes[member].contains(Vote(ballot: c, value: prior.value))
                    || (maxBal[member] > c && !votes[member].contains { vote in vote.ballot == c })
            } } }
        } }
    }

    var oneValuePerBallot: Bool {
        ballots.allSatisfy { b in values.filter { v in
            acceptors.contains { a in votes[a].contains(Vote(ballot: b, value: v)) }
        }.count <= 1 }
    }

    @TLAName("Inv") @Invariant var invariant: Bool { typeOK && votesSafe && oneValuePerBallot }

    var chosen: Set<Choice> {
        values.filter { v in ballots.contains { b in quorums.contains { quorum in quorum.allSatisfy { a in
            votes[a].contains(Vote(ballot: b, value: v))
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
            .run("published",
                     configuration: .init(maxBallot: 2, acceptors: [.a1, .a2, .a3], values: [.v1, .v2], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
                     checking: [.Inv, .prop_156180051387248000],
                     deadlock: nil)
        }
    }

    package static var mcVoting: Run {
        get throws {
            .run("MCVoting",
                     configuration: .init(maxBallot: 1, acceptors: [.a1, .a2, .a3], values: [.v1, .v2], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
                     checking: [.Inv, .ConsensusSpecBar],
                     deadlock: nil,
                     symmetry: .ballotSymmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [published, mcVoting] } }
}
