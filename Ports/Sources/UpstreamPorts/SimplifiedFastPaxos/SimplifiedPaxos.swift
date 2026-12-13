// Replicas collect promises and accept a value once a quorum has voted for it.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SimplifiedFastPaxos/Paxos.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SimplifiedPaxosModel {
    package enum Replica: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case r1, r2, r3, r4
        package static let defaultValue = Self.r1
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum Value: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case v1, v2, v3, none, any
        package static let defaultValue = Self.none
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum MessageKind: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case prepare = "P1a", promise = "P1b", proposal = "P2a", vote = "P2b"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .prepare }
        package var tlaValue: TLAValue { .string(rawValue) }
    }
    package struct Prepare: Hashable, Sendable {
        package let type: MessageKind
        package let ballot: Int
    }
    package struct Promise: Hashable, Sendable {
        package let type: MessageKind
        package let ballot: Int
        package let acceptor: Replica
        package let maxVBallot: Int
        package let maxValue: Value
    }
    package struct Proposal: Hashable, Sendable {
        package let type: MessageKind
        package let ballot: Int
        package let value: Value
    }
    package struct Vote: Hashable, Sendable {
        package let type: MessageKind
        package let ballot: Int
        package let acceptor: Replica
        package let value: Value
    }
    package typealias PhaseOne = OneOf<Prepare, Promise>
    package typealias PhaseTwo = OneOf<Proposal, Vote>
    package typealias Message = OneOf<PhaseOne, PhaseTwo>
    package struct Configuration {
        @TLADomain(FormalSet<FormalSet<Replica>>([[.r1, .r2, .r3, .r4]])) package let replicas: FormalSet<Replica>
        @TLADomain(FormalSet<FormalSet<Value>>([[.v1, .v2, .v3]])) package let values: FormalSet<Value>
        @TLADomain(FormalSet<FormalSet<FormalSet<Replica>>>([
            [[.r1, .r2, .r3], [.r1, .r2, .r4], [.r1, .r3, .r4], [.r2, .r3, .r4]]
        ]))
        package let quorums: FormalSet<FormalSet<Replica>>
    }

    package struct State {
        package var messages: FormalSet<Message> = FormalSet<Message>()
        package var decision: Value = .none
        package var maxBallot: FormalDictionary<Replica, Int>
        @TLAName("maxVBallot") package var lastVoteBallot: FormalDictionary<Replica, Int>
        @TLAName("maxValue") package var lastVoteValue: FormalDictionary<Replica, Value>
    }

    package enum Action: String, CaseIterable, Sendable {
        case prepare = "PaxosPrepare", promise = "PaxosPromise", accept = "PaxosAccept"
        case accepted = "PaxosAccepted", decide = "PaxosDecide"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Paxos") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let replicas = config.replicas
            let values = config.values
            let ballots = IntRange(0, through: 2)
            let quorums = config.quorums
            let initialBallots = FormalDictionary<Replica, Int>.mapping(over: replicas) { _ in 0 }
            let state = State.initially(in: scope,
                maxBallot: .value(initialBallots), lastVoteBallot: .value(initialBallots),
                lastVoteValue: .value(FormalDictionary<Replica, Value>.mapping(over: replicas) { _ in Value.none }))

            Assume(!values.contains(Value.any) && !values.contains(Value.none))
            Assume(quorums.allSatisfy { q in q.isSubset(of: replicas) && replicas.count.integerDivided(by: 2) < q.count })
            Assume(quorums.allSatisfy { q in quorums.allSatisfy { r in !q.intersection(r).isEmpty } })

            let prepares = state.messages.filter { m in m.recordFields == Set<String>(["type", "ballot"]) }.mapping { m in m.assuming(Prepare.self) }
            let promises = state.messages.filter { m in m.recordFields == Set<String>(["type", "ballot", "acceptor", "maxVBallot", "maxValue"]) }.mapping { m in m.assuming(Promise.self) }
            let proposals = state.messages.filter { m in m.recordFields == Set<String>(["type", "ballot", "value"]) }.mapping { m in m.assuming(Proposal.self) }
            let votes = state.messages.filter { m in m.recordFields == Set<String>(["type", "ballot", "acceptor", "value"]) }.mapping { m in m.assuming(Vote.self) }

            Do(Action.prepare) {
                With(IntRange(1, through: 2)) { ballot in
                    state.messages.insert(Message.first(PhaseOne.first(Prepare.expression(type: MessageKind.prepare, ballot: ballot))))
                }
            }
            Do(Action.promise) {
                With(replicas, ballots) { acceptor, ballot in
                    Guard(state.messages.contains(Message.first(PhaseOne.first(Prepare.expression(type: MessageKind.prepare, ballot: ballot)))))
                    Guard(state.maxBallot[acceptor] < ballot)
                    state.maxBallot[acceptor].set(ballot)
                    state.messages.insert(Message.first(PhaseOne.second(Promise.expression(type: MessageKind.promise, ballot: ballot,
                        acceptor: acceptor, maxVBallot: state.lastVoteBallot[acceptor], maxValue: state.lastVoteValue[acceptor]))))
                }
            }
            Do(Action.accept) {
                With(ballots, quorums) { ballot, quorum in
                    Guard(!proposals.contains { proposal in proposal.ballot == ballot })
                    let replies = promises.filter { reply in reply.ballot == ballot && quorum.contains(reply.acceptor) }
                    Guard(quorum.allSatisfy { acceptor in replies.contains { reply in reply.acceptor == acceptor } })
                    With(values) { value in
                        Guard(replies.allSatisfy { reply in reply.maxValue == Value.none }
                            || Select(from: replies) { reply in
                                replies.allSatisfy { other in other.maxVBallot <= reply.maxVBallot }
                            }.maxValue == value)
                        state.messages.insert(Message.second(PhaseTwo.first(Proposal.expression(type: MessageKind.proposal, ballot: ballot, value: value))))
                    }
                }
            }
            Do(Action.accepted) {
                With(replicas, ballots, values) { acceptor, ballot, value in
                    Guard(state.messages.contains(Message.second(PhaseTwo.first(Proposal.expression(type: MessageKind.proposal, ballot: ballot, value: value)))))
                    Guard(state.maxBallot[acceptor] <= ballot)
                    state.maxBallot[acceptor].set(ballot)
                    state.lastVoteBallot[acceptor].set(ballot)
                    state.lastVoteValue[acceptor].set(value)
                    state.messages.insert(Message.second(PhaseTwo.second(Vote.expression(type: MessageKind.vote, ballot: ballot,
                        acceptor: acceptor, value: value))))
                }
            }
            let decide = Do(Action.decide) {
                With(ballots, quorums) { ballot, quorum in
                    let replies = votes.filter { vote in vote.ballot == ballot && quorum.contains(vote.acceptor) }
                    Guard(quorum.allSatisfy { acceptor in replies.contains { vote in vote.acceptor == acceptor } })
                    With(values) { value in
                        Guard(replies.contains { vote in vote.value == value })
                        state.decision.set(value)
                    }
                }
            }
            StrongFairness(decide)

            let undecidedOrValue = values.inserting(Value.none)
            let anyOrValue = values.inserting(Value.any)
            let typedPrepares = prepares.allSatisfy { m in m.type == MessageKind.prepare && ballots.contains(m.ballot) && m.ballot != 0 }
            let typedPromises = promises.allSatisfy { m in
                m.type == MessageKind.promise && replicas.contains(m.acceptor) && ballots.contains(m.ballot)
                    && ballots.contains(m.maxVBallot) && undecidedOrValue.contains(m.maxValue)
            }
            let typedProposals = proposals.allSatisfy { m in m.type == MessageKind.proposal && ballots.contains(m.ballot) && anyOrValue.contains(m.value) }
            let typedVotes = votes.allSatisfy { m in
                m.type == MessageKind.vote && ballots.contains(m.ballot) && replicas.contains(m.acceptor) && values.contains(m.value)
            }
            Invariant("PaxosTypeOK") {
                state.messages.count == prepares.count + promises.count + proposals.count + votes.count
                typedPrepares && typedPromises && typedProposals && typedVotes
                undecidedOrValue.contains(state.decision)
                state.maxBallot.keys == replicas.expr && state.lastVoteBallot.keys == replicas.expr && state.lastVoteValue.keys == replicas.expr
                replicas.allSatisfy { r in ballots.contains(state.maxBallot[r]) && ballots.contains(state.lastVoteBallot[r]) && undecidedOrValue.contains(state.lastVoteValue[r]) }
            }
            Invariant("PaxosNontriviality") {
                state.decision == Value.none || proposals.contains { m in m.value == state.decision }
                promises.allSatisfy { m in
                    (values.contains(m.maxValue) || m.maxVBallot == 0) && (m.maxValue == Value.none || m.maxVBallot > 0)
                }
            }
            Temporal("PaxosConsistency", .alwaysStep(on: state.decision) { before, after in before == Value.none })
            // Check the selected step property on the full graph; the published CFG also uses symmetry.
            let paxosSymmetry = Symmetry(independently: values, replicas)
            paxosSymmetry
        }
    }
}

package enum SimplifiedPaxosChecks {
    package typealias Run = SimplifiedPaxosModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     configuration: .init(replicas: [.r1, .r2, .r3, .r4], values: [.v1, .v2, .v3], quorums: [[.r1, .r2, .r3], [.r1, .r2, .r4], [.r1, .r3, .r4], [.r2, .r3, .r4]]),
                     checking: [.PaxosTypeOK, .PaxosNontriviality, .PaxosConsistency])
        }
    }

    package static var symmetricSafety: Run {
        get throws {
            try .run("symmetricSafety",
                     configuration: .init(replicas: [.r1, .r2, .r3, .r4], values: [.v1, .v2, .v3], quorums: [[.r1, .r2, .r3], [.r1, .r2, .r4], [.r1, .r3, .r4], [.r2, .r3, .r4]]),
                     checking: [.PaxosTypeOK, .PaxosNontriviality],
                     symmetry: .paxosSymmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [published, symmetricSafety] } }
}
