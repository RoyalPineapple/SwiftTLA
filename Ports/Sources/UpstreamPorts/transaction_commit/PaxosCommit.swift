// Each resource manager runs one Paxos instance. All must prepare to commit; one abort suffices.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/transaction_commit/PaxosCommit.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum PaxosCommitModel {
    package enum Manager: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case r1, r2
        package static let defaultValue = Self.r1
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum Acceptor: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a1, a2, a3
        package static let defaultValue = Self.a1
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct AcceptedState: Hashable, Sendable, FormalCollectionElement {
        package let mbal: Int
        package let bal: Int
        package let val: FormalString
    }
    package struct Prepare: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let ins: Manager
        package let bal: Int
    }
    package struct Promise: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let ins: Manager
        package let mbal: Int
        package let bal: Int
        package let val: FormalString
        package let acc: Acceptor
    }
    package struct Proposal: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let ins: Manager
        package let bal: Int
        package let val: FormalString
    }
    package struct Vote: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let acc: Acceptor
        package let ins: Manager
        package let bal: Int
        package let val: FormalString
    }
    package struct Decision: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
    }
    package typealias PhaseOne = OneOf<Prepare, Promise>
    package typealias PhaseTwo = OneOf<Proposal, Vote>
    package typealias PhaseMessage = OneOf<PhaseOne, PhaseTwo>
    package typealias Message = OneOf<PhaseMessage, Decision>

    package struct Configuration {
        @TLADomain(FormalSet<FormalSet<FormalSet<Acceptor>>>([
                FormalSet<FormalSet<Acceptor>>([[Acceptor.a1, Acceptor.a2], [Acceptor.a1, Acceptor.a3], [Acceptor.a2, Acceptor.a3]])
            ])) package let quorums: FormalSet<FormalSet<Acceptor>>
    }

    package struct State {
        package var rmState: FormalDictionary<Manager, FormalString>
        package var aState: FormalDictionary<Manager, FormalDictionary<Acceptor, AcceptedState>>
        package var msgs: FormalSet<Message> = FormalSet<Message>()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("RMPrepare") case prepare(manager: Manager)
        @TLAName("RMChooseToAbort") case abort(manager: Manager)
        @TLAName("RMRcvCommitMsg") case receiveCommit(manager: Manager)
        @TLAName("RMRcvAbortMsg") case receiveAbort(manager: Manager)
        @TLAName("Phase1a") case requestPromise(ballot: Int, manager: Manager)
        @TLAName("Phase1b") case promise(acceptor: Acceptor)
        @TLAName("Phase2a") case propose(ballot: Int, manager: Manager)
        @TLAName("Phase2b") case vote(acceptor: Acceptor)
        @TLAName("Decide") case decide
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "PaxosCommit") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let managers = FormalSet<Manager>([Manager.r1, Manager.r2])
            let acceptors = FormalSet<Acceptor>([Acceptor.a1, Acceptor.a2, Acceptor.a3])
            let quorums = config.quorums
            Assume(quorums.allSatisfy { q in q.isSubset(of: acceptors) })
            Assume(quorums.allSatisfy { q in quorums.allSatisfy { other in !q.intersection(other).isEmpty } })
            let ballots = IntRange(0, through: 1)
            let laterBallots = IntRange(1, through: 1)
            let outcomes = Set<FormalString>(["prepared", "aborted"])
            let initial = AcceptedState.expression(mbal: 0, bal: -1, val: Expr<FormalString>("none"))
            let machineState = State.initially(in: scope,
                rmState: .value(FormalDictionary<Manager, FormalString>.mapping(over: managers) { _ in "working" }),
                aState: .value(FormalDictionary<Manager, FormalDictionary<Acceptor, AcceptedState>>.mapping(over: managers) { _ in
                FormalDictionary<Acceptor, AcceptedState>.mapping(over: acceptors) { _ in initial }
            }))

            let prepares = machineState.msgs.filter { m in m.recordFields == Set<String>(["type", "ins", "bal"]) }.mapping { m in m.assuming(Prepare.self) }
            let promises = machineState.msgs.filter { m in m.recordFields == Set<String>(["type", "ins", "mbal", "bal", "val", "acc"]) }.mapping { m in m.assuming(Promise.self) }
            let proposals = machineState.msgs.filter { m in m.recordFields == Set<String>(["type", "ins", "bal", "val"]) }.mapping { m in m.assuming(Proposal.self) }
            let votes = machineState.msgs.filter { m in m.recordFields == Set<String>(["type", "ins", "bal", "val", "acc"]) }.mapping { m in m.assuming(Vote.self) }
            let decisions = machineState.msgs.filter { m in m.recordFields == Set<String>(["type"]) }.mapping { m in m.assuming(Decision.self) }

            Do(Action.Label.prepare, over: managers) { manager in
                Guard(machineState.rmState[manager] == "working")
                machineState.rmState[manager].set("prepared")
                machineState.msgs.insert(Message.first(PhaseMessage.second(PhaseTwo.first(Proposal.expression(type: Expr<FormalString>("phase2a"), ins: manager, bal: 0, val: Expr<FormalString>("prepared"))))))
            }
            Do(Action.Label.abort, over: managers) { manager in
                Guard(machineState.rmState[manager] == "working")
                machineState.rmState[manager].set("aborted")
                machineState.msgs.insert(Message.first(PhaseMessage.second(PhaseTwo.first(Proposal.expression(type: Expr<FormalString>("phase2a"), ins: manager, bal: 0, val: Expr<FormalString>("aborted"))))))
            }
            Do(Action.Label.receiveCommit, over: managers) { manager in
                Guard(machineState.msgs.contains(Message.second(Decision.expression(type: Expr<FormalString>("Commit")))))
                machineState.rmState[manager].set("committed")
            }
            Do(Action.Label.receiveAbort, over: managers) { manager in
                Guard(machineState.msgs.contains(Message.second(Decision.expression(type: Expr<FormalString>("Abort")))))
                machineState.rmState[manager].set("aborted")
            }
            Do(Action.Label.requestPromise, over: laterBallots, managers) { ballot, manager in
                machineState.msgs.insert(Message.first(PhaseMessage.first(PhaseOne.first(Prepare.expression(type: Expr<FormalString>("phase1a"), ins: manager, bal: ballot)))))
            }
            Do(Action.Label.promise, over: acceptors) { acceptor in
                With(managers, laterBallots) { manager, ballot in
                    Guard(machineState.msgs.contains(Message.first(PhaseMessage.first(PhaseOne.first(Prepare.expression(type: Expr<FormalString>("phase1a"), ins: manager, bal: ballot))))))
                    Guard(machineState.aState[manager][acceptor].mbal < ballot)
                    machineState.msgs.insert(Message.first(PhaseMessage.first(PhaseOne.second(Promise.expression(
                        type: Expr<FormalString>("phase1b"), ins: manager, mbal: ballot, bal: machineState.aState[manager][acceptor].bal,
                        val: machineState.aState[manager][acceptor].val, acc: acceptor)))))
                    machineState.aState[manager][acceptor].mbal.set(ballot)
                }
            }
            Do(Action.Label.propose, over: laterBallots, managers) { ballot, manager in
                Guard(!proposals.contains { m in m.bal == ballot && m.ins == manager })
                With(quorums) { quorum in
                    let replies = promises.filter { m in m.ins == manager && m.mbal == ballot && quorum.contains(m.acc) }
                    Guard(quorum.allSatisfy { acceptor in replies.contains { m in m.acc == acceptor } })
                    let value = If(replies.allSatisfy { m in m.bal == -1 }, then: "aborted", else:
                        Select(from: replies) { m in replies.allSatisfy { other in other.bal <= m.bal } }.val)
                    machineState.msgs.insert(Message.first(PhaseMessage.second(PhaseTwo.first(Proposal.expression(type: Expr<FormalString>("phase2a"), ins: manager, bal: ballot, val: value)))))
                }
            }
            Do(Action.Label.vote, over: acceptors) { acceptor in
                With(managers, ballots, outcomes) { manager, ballot, value in
                    Guard(machineState.msgs.contains(Message.first(PhaseMessage.second(PhaseTwo.first(Proposal.expression(type: Expr<FormalString>("phase2a"), ins: manager, bal: ballot, val: value))))))
                    Guard(machineState.aState[manager][acceptor].mbal <= ballot)
                    machineState.aState[manager][acceptor].set(AcceptedState.expression(mbal: ballot, bal: ballot, val: value))
                    machineState.msgs.insert(Message.first(PhaseMessage.second(PhaseTwo.second(Vote.expression(type: Expr<FormalString>("phase2b"), acc: acceptor, ins: manager, bal: ballot, val: value)))))
                }
            }
            let prepared = managers.filter { manager in ballots.contains { ballot in quorums.contains { quorum in
                quorum.allSatisfy { acceptor in machineState.msgs.contains(Message.first(PhaseMessage.second(PhaseTwo.second(
                    Vote.expression(type: Expr<FormalString>("phase2b"), acc: acceptor, ins: manager, bal: ballot, val: Expr<FormalString>("prepared")))))) }
            } } }
            let aborted = managers.filter { manager in ballots.contains { ballot in quorums.contains { quorum in
                quorum.allSatisfy { acceptor in machineState.msgs.contains(Message.first(PhaseMessage.second(PhaseTwo.second(
                    Vote.expression(type: Expr<FormalString>("phase2b"), acc: acceptor, ins: manager, bal: ballot, val: Expr<FormalString>("aborted")))))) }
            } } }
            Do(Action.Label.decide) {
                Either {
                    When(managers.allSatisfy { manager in prepared.contains(manager) }) {
                        machineState.msgs.insert(Message.second(Decision.expression(type: Expr<FormalString>("Commit"))))
                    }
                    When(!aborted.isEmpty) { machineState.msgs.insert(Message.second(Decision.expression(type: Expr<FormalString>("Abort")))) }
                }
            }
            let states = Set<FormalString>(["working", "prepared", "committed", "aborted"])
            let previousBallots = IntRange(-1, through: 1)
            let previousValues = Set<FormalString>(["prepared", "aborted", "none"])
            Invariant("PCTypeOK") {
                Functions(from: managers, to: states).contains(machineState.rmState)
                machineState.aState.keys == managers && managers.allSatisfy { manager in
                    machineState.aState[manager].keys == acceptors && acceptors.allSatisfy { acceptor in
                        let state = machineState.aState[manager][acceptor]
                        return ballots.contains(state.mbal) && previousBallots.contains(state.bal) && previousValues.contains(state.val)
                    }
                }
                prepares.count + promises.count + proposals.count + votes.count + decisions.count == machineState.msgs.count
                prepares.allSatisfy { m in m.type == "phase1a" && managers.contains(m.ins) && laterBallots.contains(m.bal) }
                promises.allSatisfy { m in m.type == "phase1b" && managers.contains(m.ins) && acceptors.contains(m.acc)
                    && ballots.contains(m.mbal) && previousBallots.contains(m.bal) && previousValues.contains(m.val) }
                proposals.allSatisfy { m in m.type == "phase2a" && managers.contains(m.ins) && ballots.contains(m.bal) && outcomes.contains(m.val) }
                votes.allSatisfy { m in m.type == "phase2b" && managers.contains(m.ins) && acceptors.contains(m.acc)
                    && ballots.contains(m.bal) && outcomes.contains(m.val) }
                decisions.allSatisfy { m in m.type == "Commit" || m.type == "Abort" }
            }
        }
    }
}

package enum PaxosCommitChecks {
    package typealias Run = PaxosCommitModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     configuration: .init(quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
                     checking: [.PCTypeOK])
        }
    }
}
