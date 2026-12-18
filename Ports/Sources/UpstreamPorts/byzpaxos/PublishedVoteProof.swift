// Acceptors raise their ballot or cast a safe vote. A quorum of matching votes chooses a value.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byzpaxos/VoteProof.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "VoteProof")
package struct PublishedVoteProofModel {
    package enum Proposal: CaseIterable {
        @TLAName("v1") case one
        @TLAName("v2") case two
    }

    package enum Voter: CaseIterable {
        case a1, a2, a3
    }

    @TLAName("Value") package let value: Set<Proposal>
    @TLAName("Acceptor") package let acceptor: Set<Voter>
    @TLAName("Ballot") @TLADomain(Set<Set<Int>>([Set([0, 1, 2])])) package let ballot: Set<Int>
    @TLAName("Quorum") @TLADomain(Set<Set<Set<Voter>>>([
            Set<Set<Voter>>([[.a1, .a2], [.a1, .a3], [.a2, .a3], [.a1, .a2, .a3]])
        ])) package let quorum: Set<Set<Voter>>

    private(set) package var votes: [Voter: Set<Pair<Int, Proposal>>]
    private(set) package var maxBal: [Voter: Int]

    init(value: Set<Proposal>, acceptor: Set<Voter>, ballot: Set<Int>, quorum: Set<Set<Voter>>) {
        self.value = value
        self.acceptor = acceptor
        self.ballot = ballot
        self.quorum = quorum
        votes = Dictionary(uniqueKeysWithValues: acceptor.map { voter in (voter, Set<Pair<Int, Proposal>>()) })
        maxBal = Dictionary(uniqueKeysWithValues: acceptor.map { voter in (voter, -1) })
    }

    var voters: Set<Voter> { acceptor }
    var proposals: Set<Proposal> { value }
    var ballots: Set<Int> { ballot }
    var quorums: Set<Set<Voter>> { quorum }

    @Assumption var votersExist: Bool { !voters.isEmpty }
    @Assumption var proposalsExist: Bool { !proposals.isEmpty }
    @Assumption var quorumMembersAreVoters: Bool { quorums.allSatisfy { group in group.isSubset(of: voters) } }
    @Assumption var quorumsIntersect: Bool {
        quorums.allSatisfy { first in quorums.allSatisfy { second in !first.intersection(second).isEmpty } }
    }

    static func safeAt(
        _ ballot: Int, _ proposal: Proposal, _ quorums: Set<Set<Voter>>, _ proposals: Set<Proposal>,
        _ votes: [Voter: Set<Pair<Int, Proposal>>], _ maxBal: [Voter: Int]
    ) -> Bool {
        func safe(_ current: Int) -> Bool {
            current == 0 || quorums.contains { group in
                group.allSatisfy { voter in maxBal[voter]! >= current }
                    && (-1..<current).contains { prior in
                        (prior == -1 || (safe(prior) && group.allSatisfy { voter in
                            proposals.allSatisfy { candidate in
                                !votes[voter]!.contains(Pair(first: prior, second: candidate)) || candidate == proposal
                            }
                        })) && ((prior + 1)..<current).allSatisfy { later in
                            group.allSatisfy { voter in proposals.allSatisfy { candidate in
                                !votes[voter]!.contains(Pair(first: later, second: candidate))
                            } }
                        }
                    }
            }
        }
        return safe(ballot)
    }

    // One quorum must agree on both the value and the ballot.
    var chosen: Set<Proposal> {
        proposals.filter { proposal in
            ballots.contains { round in
                quorums.contains { group in
                    group.allSatisfy { voter in votes[voter]!.contains(Pair(first: round, second: proposal)) }
                }
            }
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(votes.keys) == voters && Set(maxBal.keys) == voters && voters.allSatisfy { voter in
            votes[voter]!.allSatisfy { vote in ballots.contains(vote.first) && proposals.contains(vote.second) }
                && (maxBal[voter]! == -1 || ballots.contains(maxBal[voter]!))
        }
    }

    @TLAName("VInv1") @Invariant var oneVotePerBallot: Bool {
        voters.allSatisfy { voter in
            votes[voter]!.allSatisfy { first in
                votes[voter]!.allSatisfy { second in first.first != second.first || first.second == second.second }
            }
        }
    }

    @TLAName("VInv2") @Invariant var safeVotes: Bool {
        voters.allSatisfy { voter in
            votes[voter]!.allSatisfy { vote in Self.safeAt(vote.first, vote.second, quorums, proposals, votes, maxBal) }
        }
    }

    @TLAName("VInv3") @Invariant var consistentVotes: Bool {
        voters.allSatisfy { voter in
            voters.allSatisfy { peer in
                votes[voter]!.allSatisfy { first in
                    votes[peer]!.allSatisfy { second in first.first != second.first || first.second == second.second }
                }
            }
        }
    }

    @TLAName("VInv4") @Invariant var votesWithinPromise: Bool {
        voters.allSatisfy { voter in
            ballots.allSatisfy { round in
                maxBal[voter]! >= round || proposals.allSatisfy { proposal in
                    !votes[voter]!.contains(Pair(first: round, second: proposal))
                }
            }
        }
    }

    @Action mutating func acceptor(@In(\Self.voters) acceptor: Voter) throws {
        let round = try oneOf(ballots)
        if try oneOf([true, false]) {
            try require(round > maxBal[acceptor]!)
            maxBal[acceptor] = round
        } else {
            let proposal = try oneOf(proposals)
            try require(maxBal[acceptor]! <= round)
            try require(proposals.allSatisfy { candidate in
                !votes[acceptor]!.contains(Pair(first: round, second: candidate))
            })
            try require(voters.subtracting(Set([acceptor])).allSatisfy { peer in
                proposals.allSatisfy { candidate in
                    !votes[peer]!.contains(Pair(first: round, second: candidate)) || candidate == proposal
                }
            })
            try require(Self.safeAt(round, proposal, quorums, proposals, votes, maxBal))
            votes[acceptor]!.insert(Pair(first: round, second: proposal))
            maxBal[acceptor] = round
        }
    }

    // Raising a ballot or casting a vote short of a quorum can leave Consensus's view unchanged.
    @TLAName("Refines") @Refinement(behavior: .initialAndNext)
    var consensus: (configuration: ConsensusModel.Configuration, state: ConsensusModel.State) {
        (configuration: .init(choices: SwiftTLA.formalProjection(proposals)), state: .init(chosen: SwiftTLA.formalProjection(chosen)))
    }
}

package enum PublishedVoteProofChecks {
    package typealias Run = PublishedVoteProofModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     configuration: .init(value: [.one, .two], acceptor: [.a1, .a2, .a3], ballot: [0, 1, 2], quorum: [[.a1, .a2], [.a1, .a3], [.a2, .a3], [.a1, .a2, .a3]]),
                     checking: [.TypeOK, .VInv1, .VInv2, .VInv3, .VInv4, .Refines],
                     deadlock: nil)
        }
    }
}
