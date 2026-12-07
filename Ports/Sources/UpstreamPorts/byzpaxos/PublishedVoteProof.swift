// Acceptors raise their ballot or cast a safe vote. A quorum of matching votes chooses a value.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/byzpaxos/VoteProof.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum PublishedVoteProofModel {
    package enum Proposal: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case one = "v1", two = "v2"
        package static var defaultValue: Self { .one }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Voter: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a1, a2, a3
        package static var defaultValue: Self { .a1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Configuration {
        @TLAName("Value") @TLADomain(Subsets(of: Proposal.all.assuming(FormalSet<Proposal>.self))) package let value: FormalSet<Proposal>
        @TLAName("Acceptor") @TLADomain(Subsets(of: Voter.all.assuming(FormalSet<Voter>.self))) package let acceptor: FormalSet<Voter>
        @TLAName("Ballot") @TLADomain(Set<Set<Int>>([Set([0, 1, 2])])) package let ballot: Set<Int>
        @TLAName("Quorum") @TLADomain(FormalSet<FormalSet<FormalSet<Voter>>>([
                FormalSet<FormalSet<Voter>>([[.a1, .a2], [.a1, .a3], [.a2, .a3], [.a1, .a2, .a3]])
            ])) package let quorum: FormalSet<FormalSet<Voter>>
    }

    package struct State {
        package var votes: FormalDictionary<Voter, FormalSet<Pair<Int, Proposal>>>
        package var maxBal: FormalDictionary<Voter, Int>
    }

    package enum Action: Hashable, Sendable {
        case acceptor(acceptor: Voter)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "VoteProof") { (scope: SpecificationScope, config: Configuration.Fields) in
            let proposals = config.value
            let voters = config.acceptor
            let ballots = config.ballot
            let quorums = config.quorum
            Assume(!voters.isEmpty)
            Assume(!proposals.isEmpty)
            Assume(quorums.allSatisfy { quorum in quorum.isSubset(of: voters) })
            Assume(quorums.allSatisfy { first in quorums.allSatisfy { second in !first.intersection(second).isEmpty } })
            let state = State.initially(in: scope,
                votes: .value(FormalDictionary<Voter, FormalSet<Pair<Int, Proposal>>>.mapping(over: voters) { _ in FormalSet<Pair<Int, Proposal>>() }),
                maxBal: .value(FormalDictionary<Voter, Int>.mapping(over: voters) { _ in -1 }))

            FormalDefinition("SafeAt", taking: Int.self, Proposal.self, plusCalPhase: .define) { ballot, value -> Expr<Bool> in
                LetRec("SA", over: ballots, taking: Int.self, { (recursion: LocalRecursion<Int, Bool>, currentBallot) in
                    currentBallot == 0 || quorums.contains { quorum in
                        quorum.expr.allSatisfy { acceptor in
                            state.maxBal[acceptor] >= currentBallot.expr
                        } && IntRange(-1, through: currentBallot.expr - 1).contains { priorBallot in
                            ((priorBallot == -1) || (
                                recursion(priorBallot.expr)
                                    && quorum.expr.allSatisfy { acceptor in
                                        proposals.allSatisfy { candidate in
                                            !state.votes[acceptor].contains(Pair<Int, Proposal>.literal(priorBallot.expr, candidate.expr))
                                                || candidate == value
                                        }
                                    }
                            )) && IntRange(priorBallot.expr + 1, through: currentBallot.expr - 1).allSatisfy { laterBallot in
                                quorum.expr.allSatisfy { acceptor in
                                    proposals.allSatisfy { candidate in
                                        !state.votes[acceptor].contains(Pair<Int, Proposal>.literal(laterBallot.expr, candidate.expr))
                                    }
                                }
                            }
                        }
                    }
                }, in: { recursion in
                    recursion(ballot)
                })
            }

            // Votes from different ballots cannot be pooled. One quorum must agree on both the value and the ballot.
            FormalDefinition("ChosenIn", taking: Int.self, Proposal.self, plusCalPhase: .define) { ballot, value -> Expr<Bool> in
                quorums.contains { quorum in
                    quorum.expr.allSatisfy { acceptor in
                        state.votes[acceptor].contains(Pair<Int, Proposal>.literal(ballot, value))
                    }
                }
            }

            FormalDefinition(
                "chosen",
                parameters: [],
                body: proposals.filter { value in
                    ballots.contains { ballot in
                        FormalCall(as: Bool.self, "ChosenIn", ballot.expr, value.expr)
                    }
                },
                plusCalPhase: .define,
                dependsOn: ["ChosenIn"]
            )

            Invariant("TypeOK") {
                state.votes.keys == voters.assuming(FormalSet<Voter>.self)
                state.maxBal.keys == voters.assuming(FormalSet<Voter>.self)
                voters.allSatisfy { a in
                    state.votes[a].allSatisfy { vote in ballots.contains(vote.first()) && proposals.contains(vote.second()) }
                        && (state.maxBal[a] == -1 || ballots.contains(state.maxBal[a]))
                }
            }
            Invariant("VInv1") {
                voters.allSatisfy { a in
                    state.votes[a].allSatisfy { first in
                        state.votes[a].allSatisfy { second in
                            first.first() != second.first() || first.second() == second.second()
                        }
                    }
                }
            }
            Invariant("VInv2") {
                voters.allSatisfy { a in
                    state.votes[a].allSatisfy { vote in FormalCall(as: Bool.self, "SafeAt", vote.first(), vote.second()) }
                }
            }
            Invariant("VInv3") {
                voters.allSatisfy { a in
                    voters.allSatisfy { peer in
                        state.votes[a].allSatisfy { first in
                            state.votes[peer].allSatisfy { second in
                                first.first() != second.first() || first.second() == second.second()
                            }
                        }
                    }
                }
            }
            Invariant("VInv4") {
                voters.allSatisfy { a in
                    ballots.allSatisfy { b in
                        state.maxBal[a] >= b || proposals.allSatisfy { v in !state.votes[a].contains(Pair<Int, Proposal>.literal(b.expr, v.expr)) }
                    }
                }
            }

            let increaseMaxBal = Macro { (ballot: MacroParameter<Int>, acceptor: MacroParameter<Voter>) in
                Guard(ballot.expr > state.maxBal[acceptor])
                state.maxBal.set(state.maxBal.updating(acceptor, to: ballot.expr))
            }
            let voteFor = Macro { (vote: MacroParameter<Pair<Int, Proposal>>, acceptor: MacroParameter<Voter>) in
                Guard(
                    state.maxBal[acceptor] <= vote.expr.first()
                        && proposals.allSatisfy { candidate in
                            !state.votes[acceptor].contains(Pair<Int, Proposal>.literal(vote.expr.first(), candidate.expr))
                        }
                        && voters.removing(acceptor.expr).allSatisfy { peer in
                            proposals.allSatisfy { candidate in
                                !state.votes[peer].contains(Pair<Int, Proposal>.literal(vote.expr.first(), candidate.expr))
                                    || candidate == vote.expr.second()
                            }
                        }
                        && FormalCall(as: Bool.self, "SafeAt", vote.expr.first(), vote.expr.second())
                )
                state.votes.set(state.votes.updating(
                    acceptor,
                    to: state.votes[acceptor].inserting(Pair<Int, Proposal>.literal(vote.expr.first(), vote.expr.second()))
                ))
                state.maxBal.set(state.maxBal.updating(acceptor, to: vote.expr.first()))
            }

            Do(Action.Label.acceptor, over: voters) { acceptor in
                With(ballots) { ballot in
                    Either {
                        increaseMaxBal(ballot.expr, acceptor)
                    } or: {
                        With(proposals) { value in
                            voteFor(Pair<Int, Proposal>.literal(ballot.expr, value.expr), acceptor)
                        }
                    }
                }
            }
            let C = Instance(of: ConsensusModel.Machine.self) {
                Bind(\.choices, projecting: proposals)
            }
            // Consensus sees only chosen values. Raising a ballot or casting a vote short of a quorum can leave that view unchanged.
            Refinement("Refines", instance: C, behavior: .initialAndNext) {
                Map(\.chosen, projecting: FormalCall(as: FormalSet<Proposal>.self, "chosen"))
            }
        }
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
