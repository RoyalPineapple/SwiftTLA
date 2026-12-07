// Paxos processes exchange prepares, promises, proposals, and acceptances to agree on a value.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Paxos/MCPaxos.tla
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/PaxosHowToWinATuringAward/Paxos.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TuringPaxosModel {
    package enum Atom: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a1, a2, a3, v1, v2, none = "None"
        package static var defaultValue: Self { .none }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct Prepare: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let bal: Int
    }
    package struct Promise: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let acc: Atom
        package let bal: Int
        package let mbal: Int
        package let mval: Atom
    }
    package struct Propose: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let bal: Int
        package let val: Atom
    }
    package struct Accept: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let acc: Atom
        package let bal: Int
        package let val: Atom
    }
    package typealias PhaseOne = OneOf<Prepare, Promise>
    package typealias PhaseTwo = OneOf<Propose, Accept>
    package typealias Message = OneOf<PhaseOne, PhaseTwo>
    package struct Configuration {
        @TLAName("MaxBallot") @TLADomain(IntRange(1, through: 2)) package let maxBallot: Int
        @TLADomain(FormalSet<FormalSet<Atom>>([FormalSet<Atom>([.v1, .v2]), FormalSet<Atom>([.v1])])) package let values: FormalSet<Atom>
        @TLADomain(FormalSet<FormalSet<Atom>>([FormalSet<Atom>([.a1, .a2, .a3]), FormalSet<Atom>([.a1])])) package let acceptors: FormalSet<Atom>
        @TLADomain(FormalSet<FormalSet<FormalSet<Atom>>>([
                FormalSet<FormalSet<Atom>>([[Atom.a1, Atom.a2], [Atom.a1, Atom.a3], [Atom.a2, Atom.a3]]), FormalSet<FormalSet<Atom>>([[Atom.a1]])
            ])) package let quorums: FormalSet<FormalSet<Atom>>
        @TLAName("None") @TLADomain(FormalSet<Atom>([Atom.none])) package let none: Atom
    }

    package struct State {
        package var maxBal: FormalDictionary<Atom, Int>
        package var maxVBal: FormalDictionary<Atom, Int>
        package var maxVal: FormalDictionary<Atom, Atom>
        package var msgs: FormalSet<Message> = FormalSet<Message>()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Phase1a") case prepare(b: Int)
        @TLAName("Phase1b") case promise(a: Atom)
        @TLAName("Phase2a") case propose(b: Int, v: Atom)
        @TLAName("Phase2b") case accept(a: Atom)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "TuringPaxos") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let maxBallot = config.maxBallot
            let values = config.values
            let ballots = IntRange(0, through: maxBallot)
            let acceptors = config.acceptors
            let quorums = config.quorums
            let noValue = config.none
            let state = State.initially(in: scope,
                maxBal: .value(FormalDictionary<Atom, Int>.mapping(over: acceptors) { _ in -1 }),
                maxVBal: .value(FormalDictionary<Atom, Int>.mapping(over: acceptors) { _ in -1 }),
                maxVal: .value(FormalDictionary<Atom, Atom>.mapping(over: acceptors) { _ in noValue }))

            let prepares = state.msgs.filter { m in m.recordFields == Set<String>(["type", "bal"]) }.mapping { m in m.assuming(Prepare.self) }
            let promises = state.msgs.filter { m in m.recordFields == Set<String>(["type", "acc", "bal", "mbal", "mval"]) }.mapping { m in m.assuming(Promise.self) }
            let proposals = state.msgs.filter { m in m.recordFields == Set<String>(["type", "bal", "val"]) }.mapping { m in m.assuming(Propose.self) }
            let accepts = state.msgs.filter { m in m.recordFields == Set<String>(["type", "acc", "bal", "val"]) }.mapping { m in m.assuming(Accept.self) }

            Do(Action.Label.prepare, over: ballots) { b in
                state.msgs.insert(Message.first(PhaseOne.first(Prepare.expression(type: Expr<FormalString>("1a"), bal: b))))
            }
            Do(Action.Label.promise, over: acceptors) { a in
                With(ballots) { b in
                    Guard(state.msgs.contains(Message.first(PhaseOne.first(Prepare.expression(type: Expr<FormalString>("1a"), bal: b)))))
                    Guard(b > state.maxBal[a])
                    state.msgs.insert(Message.first(PhaseOne.second(Promise.expression(
                        type: Expr<FormalString>("1b"), acc: a, bal: b, mbal: state.maxVBal[a], mval: state.maxVal[a]))))
                    state.maxBal[a].set(b)
                }
            }
            Do(Action.Label.propose, over: ballots, values) { b, v in
                Guard(!proposals.contains { m in m.bal == b })
                With(quorums) { quorum in
                    let replies = promises.filter { m in m.bal == b && quorum.contains(m.acc) }
                    let voted = replies.filter { m in m.mbal >= 0 }
                    Guard(quorum.allSatisfy { a in replies.contains { m in m.acc == a } })
                    Guard(voted.isEmpty || voted.contains { m in m.mval == v && voted.allSatisfy { other in m.mbal >= other.mbal } })
                    state.msgs.insert(Message.second(PhaseTwo.first(Propose.expression(type: Expr<FormalString>("2a"), bal: b, val: v))))
                }
            }
            Do(Action.Label.accept, over: acceptors) { a in
                With(ballots, values) { b, v in
                    Guard(state.msgs.contains(Message.second(PhaseTwo.first(Propose.expression(type: Expr<FormalString>("2a"), bal: b, val: v)))))
                    Guard(b >= state.maxBal[a])
                    state.maxBal[a].set(b)
                    state.maxVBal[a].set(b)
                    state.maxVal[a].set(v)
                    state.msgs.insert(Message.second(PhaseTwo.second(Accept.expression(type: Expr<FormalString>("2b"), acc: a, bal: b, val: v))))
                }
            }

            let votes = FormalDictionary<Atom, FormalSet<Pair<Int, Atom>>>.mapping(over: acceptors) { a in
                accepts.filter { m in m.acc == a }.mapping { m in Pair<Int, Atom>.literal(m.bal, m.val) }.assuming(FormalSet<Pair<Int, Atom>>.self)
            }
            let previousBallots = IntRange(-1, through: maxBallot)
            let previousValues = values.inserting(noValue)
            let valueTypes = state.maxBal.keys == acceptors && state.maxVBal.keys == acceptors && state.maxVal.keys == acceptors
                && acceptors.allSatisfy { a in
                    previousBallots.contains(state.maxBal[a]) && previousBallots.contains(state.maxVBal[a]) && previousValues.contains(state.maxVal[a])
                }
            let prepareTypes = prepares.allSatisfy { m in m.type == "1a" && ballots.contains(m.bal) }
            let promiseTypes = promises.allSatisfy { m in
                m.type == "1b" && ballots.contains(m.bal) && acceptors.contains(m.acc)
                    && previousBallots.contains(m.mbal) && previousValues.contains(m.mval)
            }
            let proposalTypes = proposals.allSatisfy { m in m.type == "2a" && ballots.contains(m.bal) && values.contains(m.val) }
            let acceptTypes = accepts.allSatisfy { m in
                m.type == "2b" && ballots.contains(m.bal) && acceptors.contains(m.acc) && values.contains(m.val)
            }
            let allMessagesTyped = prepares.count + promises.count + proposals.count + accepts.count == state.msgs.count
            let typeOK = valueTypes && allMessagesTyped && prepareTypes && promiseTypes && proposalTypes && acceptTypes
            let consistentMax = acceptors.allSatisfy { a in
                state.maxBal[a] >= state.maxVBal[a] && If(state.maxVBal[a] == -1, then: state.maxVal[a] == noValue,
                    else: votes[a].contains(Pair<Int, Atom>.literal(state.maxVBal[a], state.maxVal[a])))
            }
            let validPromises = promises.allSatisfy { m in
                state.maxBal[m.acc] >= m.bal && (m.mbal < 0 || votes[m.acc].contains(Pair<Int, Atom>.literal(m.mbal, m.mval)))
            }
            let safeProposals = proposals.allSatisfy { (m: WithValue<Propose>) in
                quorums.contains { (quorum: WithValue<FormalSet<Atom>>) in
                    quorum.allSatisfy { a in state.maxBal[a] >= m.bal }
                        && IntRange(-1, through: m.bal - 1).contains { (c: WithValue<Int>) in
                            (c == -1 || quorum.contains { a in votes[a].contains(Pair<Int, Atom>.literal(c, m.val)) })
                                && quorum.allSatisfy { a in
                                    !votes[a].contains { (vote: WithValue<Pair<Int, Atom>>) in
                                        c < vote.first() && vote.first() < m.bal
                                    }
                                }
                        }
                }
            }
            let consistentProposals = proposals.allSatisfy { m in proposals.allSatisfy { other in other.bal != m.bal || other.val == m.val } }
            let acceptedProposals = accepts.allSatisfy { m in
                state.maxVBal[m.acc] >= m.bal && proposals.contains { proposal in proposal.bal == m.bal && proposal.val == m.val }
            }
            let votingTypes = votes.keys == acceptors.expr && state.maxBal.keys == acceptors.expr && acceptors.allSatisfy { a in
                IntRange(-1, through: maxBallot).contains(state.maxBal[a])
                    && votes[a].allSatisfy { vote in ballots.contains(vote.first()) && values.contains(vote.second()) }
            }
            let votesSafe = acceptors.allSatisfy { (a: WithValue<Atom>) in
                votes[a].allSatisfy { (vote: WithValue<Pair<Int, Atom>>) in
                    IntRange(0, through: vote.first() - 1).allSatisfy { (c: WithValue<Int>) in
                        quorums.contains { (quorum: WithValue<FormalSet<Atom>>) in
                            quorum.allSatisfy { (member: WithValue<Atom>) in
                                votes[member].contains(Pair<Int, Atom>.literal(c, vote.second()))
                                    || (state.maxBal[member] > c && !votes[member].contains { (prior: WithValue<Pair<Int, Atom>>) in prior.first() == c })
                            }
                        }
                    }
                }
            }
            let oneValuePerBallot = ballots.allSatisfy { b in
                values.filter { v in
                    acceptors.contains { a in votes[a].contains(Pair<Int, Atom>.literal(b, v)) }
                }.count <= 1
            }
            let publishedMax = acceptors.allSatisfy { a in
                If(state.maxVBal[a] == -1, then: state.maxVal[a] == noValue,
                    else: votes[a].contains(Pair<Int, Atom>.literal(state.maxVBal[a], state.maxVal[a])))
            }
            Invariant("Inv1") { typeOK }
            Invariant("Inv2") { publishedMax }
            Invariant("Inv3") { validPromises && safeProposals && consistentProposals }
            Invariant("Inv4") { votingTypes && votesSafe && oneValuePerBallot }
            Invariant("Inv") { typeOK && consistentMax && validPromises && safeProposals && consistentProposals && acceptedProposals }
            let voting = Instance(of: TuringVotingModel.Machine.self) {
                Bind(\.maxBallot, to: maxBallot)
                Bind(\.acceptors, projecting: acceptors)
                Bind(\.values, projecting: values)
                Bind(\.quorums, projecting: quorums)
            }
            Refinement("prop_1560336937635612000", instance: voting) {
                Map(\.votes, projecting: votes)
                Map(\.maxBal, projecting: state.maxBal)
            }
            Refinement("VotingSpecBar", instance: voting, behavior: .initialAndNext) {
                Map(\.votes, projecting: votes)
                Map(\.maxBal, projecting: state.maxBal)
            }
            let memberSymmetry = Symmetry(independently: acceptors, values)
            memberSymmetry
        }
    }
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
