// Acceptors raise their ballot or cast a safe vote. A quorum of matching votes chooses a value.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byzpaxos/VoteProof.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("VoteProof") @TLAModel
package struct PublishedVoteProofModel {
    package enum Proposal: CaseIterable {
        @TLAName("v1") case one
        @TLAName("v2") case two
    }

    package enum Voter: CaseIterable {
        case a1, a2, a3
    }

    /// A vote cast by an acceptor: upstream's `<<b, v>>` pair of ballot and value.
    package struct Vote: Hashable { package let ballot: Int; package let value: Proposal }

    @TLAName("Value") package let proposals: Set<Proposal>
    @TLAName("Acceptor") package let voters: Set<Voter>
    @TLAName("Ballot") package let ballots: Set<Int>
    @TLAName("Quorum") package let quorums: Set<Set<Voter>>

    private(set) package var votes: TotalMap<Voter, Set<Vote>>
    private(set) package var maxBal: TotalMap<Voter, Int>

    init(proposals: Set<Proposal>, voters: Set<Voter>, ballots: Set<Int>, quorums: Set<Set<Voter>>) {
        self.proposals = proposals
        self.voters = voters
        self.ballots = ballots
        self.quorums = quorums
        votes = TotalMap(keys: voters, repeating: Set<Vote>())
        maxBal = TotalMap(keys: voters, repeating: -1)
    }

    @Assumption var votersExist: Bool { !voters.isEmpty }
    @Assumption var proposalsExist: Bool { !proposals.isEmpty }
    @Assumption var quorumMembersAreVoters: Bool { quorums.allSatisfy { group in group.isSubset(of: voters) } }
    @Assumption var quorumsIntersect: Bool {
        quorums.allSatisfy { first in quorums.allSatisfy { second in !first.intersection(second).isEmpty } }
    }

    static func safeAt(
        _ ballot: Int, _ proposal: Proposal, _ quorums: Set<Set<Voter>>, _ proposals: Set<Proposal>,
        _ votes: TotalMap<Voter, Set<Vote>>, _ maxBal: TotalMap<Voter, Int>
    ) -> Bool {
        func safe(_ current: Int) -> Bool {
            current == 0 || quorums.contains { group in
                group.allSatisfy { voter in maxBal[voter] >= current }
                    && (-1..<current).contains { prior in
                        (prior == -1 || (safe(prior) && group.allSatisfy { voter in
                            proposals.allSatisfy { candidate in
                                !votes[voter].contains(Vote(ballot: prior, value: candidate)) || candidate == proposal
                            }
                        })) && ((prior + 1)..<current).allSatisfy { later in
                            group.allSatisfy { voter in proposals.allSatisfy { candidate in
                                !votes[voter].contains(Vote(ballot: later, value: candidate))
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
                    group.allSatisfy { voter in votes[voter].contains(Vote(ballot: round, value: proposal)) }
                }
            }
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(votes.keys) == voters && Set(maxBal.keys) == voters && voters.allSatisfy { voter in
            votes[voter].allSatisfy { vote in ballots.contains(vote.ballot) && proposals.contains(vote.value) }
                && (maxBal[voter] == -1 || ballots.contains(maxBal[voter]))
        }
    }

    @TLAName("VInv1") @Invariant var oneVotePerBallot: Bool {
        voters.allSatisfy { voter in
            votes[voter].allSatisfy { first in
                votes[voter].allSatisfy { second in first.ballot != second.ballot || first.value == second.value }
            }
        }
    }

    @TLAName("VInv2") @Invariant var safeVotes: Bool {
        voters.allSatisfy { voter in
            votes[voter].allSatisfy { vote in Self.safeAt(vote.ballot, vote.value, quorums, proposals, votes, maxBal) }
        }
    }

    @TLAName("VInv3") @Invariant var consistentVotes: Bool {
        voters.allSatisfy { voter in
            voters.allSatisfy { peer in
                votes[voter].allSatisfy { first in
                    votes[peer].allSatisfy { second in first.ballot != second.ballot || first.value == second.value }
                }
            }
        }
    }

    @TLAName("VInv4") @Invariant var votesWithinPromise: Bool {
        voters.allSatisfy { voter in
            ballots.allSatisfy { round in
                maxBal[voter] >= round || proposals.allSatisfy { proposal in
                    !votes[voter].contains(Vote(ballot: round, value: proposal))
                }
            }
        }
    }

    @Action mutating func acceptor(@In(\Self.voters) acceptor: Voter) throws {
        let round = try #oneOf(ballots)
        if try #oneOf([true, false]) {
            try #when(round > maxBal[acceptor])
            maxBal[acceptor] = round
        } else {
            let proposal = try #oneOf(proposals)
            try #when(maxBal[acceptor] <= round)
            try #when(proposals.allSatisfy { candidate in
                !votes[acceptor].contains(Vote(ballot: round, value: candidate))
            })
            try #when(voters.subtracting([acceptor]).allSatisfy { peer in
                proposals.allSatisfy { candidate in
                    !votes[peer].contains(Vote(ballot: round, value: candidate)) || candidate == proposal
                }
            })
            try #when(Self.safeAt(round, proposal, quorums, proposals, votes, maxBal))
            votes[acceptor].insert(Vote(ballot: round, value: proposal))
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
            .run("published",
                     configuration: .init(proposals: [.one, .two], voters: [.a1, .a2, .a3], ballots: [0, 1, 2],
                                          quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3], [.a1, .a2, .a3]]),
                     checking: [.TypeOK, .VInv1, .VInv2, .VInv3, .VInv4, .Refines],
                     deadlock: nil)
        }
    }
}
