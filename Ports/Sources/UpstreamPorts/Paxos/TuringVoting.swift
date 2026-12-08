// Acceptors raise ballots and vote under quorum rules that preserve agreement.
// The two published Voting configurations share these actions, with different ballot bounds and symmetry.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Paxos/MCVoting.tla
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/PaxosHowToWinATuringAward/Voting.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TuringVotingModel {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a1, a2, a3
        package static var defaultValue: Self { .a1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Choice: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case v1, v2
        package static var defaultValue: Self { .v1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Configuration {
        @TLAName("MaxBallot") @TLADomain(IntRange(1, through: 2)) package let maxBallot: Int
        @TLADomain(FormalSet<FormalSet<Member>>([FormalSet<Member>([.a1, .a2, .a3]), FormalSet<Member>([.a1])])) package let acceptors: FormalSet<Member>
        @TLADomain(FormalSet<FormalSet<Choice>>([FormalSet<Choice>([.v1, .v2]), FormalSet<Choice>([.v1])])) package let values: FormalSet<Choice>
        @TLADomain(FormalSet<FormalSet<FormalSet<Member>>>([
                FormalSet<FormalSet<Member>>([[Member.a1, Member.a2], [Member.a1, Member.a3], [Member.a2, Member.a3]]), FormalSet<FormalSet<Member>>([[Member.a1]])
            ])) package let quorums: FormalSet<FormalSet<Member>>
    }

    package struct State {
        package var votes: FormalDictionary<Member, FormalSet<Pair<Int, Choice>>>
        package var maxBal: FormalDictionary<Member, Int>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("IncreaseMaxBal") case increase(a: Member, b: Int)
        @TLAName("VoteFor") case vote(a: Member, b: Int, v: Choice)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "TuringVoting") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let maxBallot = config.maxBallot
            let ballots = IntRange(0, through: maxBallot)
            let acceptors = config.acceptors
            let values = config.values
            let quorums = config.quorums
            let state = State.initially(in: scope,
                votes: .value(FormalDictionary<Member, FormalSet<Pair<Int, Choice>>>.mapping(over: acceptors) { _ in
                FormalSet<Pair<Int, Choice>>()
            }),
                maxBal: .value(FormalDictionary<Member, Int>.mapping(over: acceptors) { _ in -1 }))

            Do(Action.Label.increase, over: acceptors, ballots) { a, b in
                Guard(b > state.maxBal[a])
                state.maxBal[a].set(b)
            }
            Do(Action.Label.vote, over: acceptors, ballots, values) { a, b, v in
                Guard(state.maxBal[a] <= b)
                Guard(!state.votes[a].contains { vote in vote.first() == b })
                Guard(acceptors.allSatisfy { other in
                    other == a || state.votes[other].allSatisfy { vote in vote.first() != b || vote.second() == v }
                })
                With(quorums) { quorum in
                    Guard(quorum.allSatisfy { member in state.maxBal[member] >= b })
                    let priorBallots = IntRange(-1, through: b - 1).filter { c in
                        c == -1 || quorum.contains { member in state.votes[member].contains(Pair<Int, Choice>.literal(c, v)) }
                    }
                    let observedBallots = quorum.flatMapping { (member: WithValue<Member>) in
                        state.votes[member].mapping { (vote: WithValue<Pair<Int, Choice>>) in vote.first() }
                    }
                    Guard(priorBallots.contains { (c: WithValue<Int>) in
                        !observedBallots.contains { (prior: WithValue<Int>) in c < prior && prior < b }
                    })
                    state.votes[a].set(state.votes[a].inserting(Pair<Int, Choice>.literal(b, v)))
                    state.maxBal[a].set(b)
                }
            }

            let typeOK = state.votes.keys == acceptors.expr && state.maxBal.keys == acceptors.expr && acceptors.allSatisfy { a in
                IntRange(-1, through: maxBallot).contains(state.maxBal[a])
                    && state.votes[a].allSatisfy { vote in ballots.contains(vote.first()) && values.contains(vote.second()) }
            }
            let votesSafe = acceptors.allSatisfy { (a: WithValue<Member>) in
                state.votes[a].allSatisfy { (vote: WithValue<Pair<Int, Choice>>) in
                    IntRange(0, through: vote.first() - 1).allSatisfy { (c: WithValue<Int>) in
                        quorums.contains { (quorum: WithValue<FormalSet<Member>>) in
                            quorum.allSatisfy { (member: WithValue<Member>) in
                                state.votes[member].contains(Pair<Int, Choice>.literal(c, vote.second()))
                                    || (state.maxBal[member] > c && !state.votes[member].contains { (prior: WithValue<Pair<Int, Choice>>) in prior.first() == c })
                            }
                        }
                    }
                }
            }
            let oneValuePerBallot = ballots.allSatisfy { b in
                values.filter { v in
                    acceptors.contains { a in state.votes[a].contains(Pair<Int, Choice>.literal(b, v)) }
                }.count <= 1
            }
            Invariant("Inv") { typeOK && votesSafe && oneValuePerBallot }
            let chosen = values.filter { v in
                ballots.contains { b in
                    quorums.contains { quorum in
                        quorum.allSatisfy { a in state.votes[a].contains(Pair<Int, Choice>.literal(b, v)) }
                    }
                }
            }
            let consensus = Instance(of: TuringConsensusModel.Machine.self) { Bind(\.choices, projecting: values) }
            Refinement("prop_156180051387248000", instance: consensus) { Map(\.chosen, projecting: chosen) }
            Refinement("ConsensusSpecBar", instance: consensus, behavior: .initialAndNext) {
                Map(\.chosen, projecting: chosen)
            }
            let ballotSymmetry = Symmetry(independently: acceptors, values)
            ballotSymmetry
        }
    }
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
