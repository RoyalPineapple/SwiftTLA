// Each resource manager runs one Paxos instance. All must prepare to commit; one abort suffices.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/transaction_commit/PaxosCommit.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum PaxosCommitModel {
    package enum Manager: CaseIterable {
        case r1, r2
    }
    package enum Acceptor: CaseIterable {
        case a1, a2, a3
    }
    /// What a resource manager proposes or an acceptor accepted; `none` before any vote.
    package enum Outcome: String, CaseIterable {
        case prepared, aborted
        case noValue = "none"
    }
    package struct AcceptedState: Hashable {
        package let mbal: Int
        package let bal: Int
        package let val: Outcome
    }
    /// A message, tagged with its upstream `type`: `[type |-> "phase1a", ins |-> r1, bal |-> 1]`.
    @TLATag("type")
    package enum Message: Hashable {
        @TLAName("phase1a") case prepare(ins: Manager, bal: Int)
        @TLAName("phase1b") case promise(ins: Manager, mbal: Int, bal: Int, val: Outcome, acc: Acceptor)
        @TLAName("phase2a") case proposal(ins: Manager, bal: Int, val: Outcome)
        @TLAName("phase2b") case vote(acc: Acceptor, ins: Manager, bal: Int, val: Outcome)
        @TLAName("Commit") case commit
        @TLAName("Abort") case abort
    }
    /// What a phase 1b message reports: the acceptor and the ballot and value it last accepted.
    package struct Reply: Hashable {
        package let acc: Acceptor
        package let bal: Int
        package let val: Outcome
    }

    package struct Configuration {
        @TLADomain(Set<Set<Set<Acceptor>>>([
                Set<Set<Acceptor>>([[Acceptor.a1, Acceptor.a2], [Acceptor.a1, Acceptor.a3], [Acceptor.a2, Acceptor.a3]])
            ])) package let quorums: Set<Set<Acceptor>>
    }

    package struct State {
        package var rmState: [Manager: RMState]
        package var aState: [Manager: [Acceptor: AcceptedState]]
        package var msgs: Set<Message> = Set<Message>()
    }

    package enum RMState: String, CaseIterable {
        case working, prepared, committed, aborted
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

    static func isPromise(_ m: Message, from manager: Manager, at ballot: Int) -> Bool {
        switch m {
        case .promise(let ins, let mbal, _, _, _): ins == manager && mbal == ballot
        default: false
        }
    }

    static func reply(_ m: Message) -> Reply {
        switch m {
        case .promise(_, _, let bal, let val, let acc): Reply(acc: acc, bal: bal, val: val)
        default: Reply(acc: Acceptor.a1, bal: -1, val: Outcome.noValue)
        }
    }

    static func isProposal(_ m: Message, from manager: Manager, at ballot: Int) -> Bool {
        switch m {
        case .proposal(let ins, let bal, _): ins == manager && bal == ballot
        default: false
        }
    }

    /// Upstream `Messages`: each message's ballots and values lie in their ranges.
    static func isWellTyped(_ m: Message) -> Bool {
        switch m {
        case .prepare(_, let bal): bal == 1
        case .promise(_, let mbal, let bal, _, _): mbal >= 0 && mbal <= 1 && bal >= -1 && bal <= 1
        case .proposal(_, let bal, let val): bal >= 0 && bal <= 1 && val != Outcome.noValue
        case .vote(_, _, let bal, let val): bal >= 0 && bal <= 1 && val != Outcome.noValue
        case .commit: true
        case .abort: true
        }
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "PaxosCommit") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let managers = Set<Manager>([Manager.r1, Manager.r2])
            let acceptors = Set<Acceptor>([Acceptor.a1, Acceptor.a2, Acceptor.a3])
            let quorums = config.quorums
            Assume(quorums.allSatisfy { q in q.isSubset(of: acceptors) })
            Assume(quorums.allSatisfy { q in quorums.allSatisfy { other in !q.intersection(other).isEmpty } })
            let ballots = IntRange(0, through: 1)
            let laterBallots = IntRange(1, through: 1)
            let outcomes = Set<Outcome>([Outcome.prepared, Outcome.aborted])
            let initial = AcceptedState.expression(mbal: 0, bal: -1, val: Outcome.noValue)
            let machineState = State.initially(in: scope,
                rmState: .value(Dictionary<Manager, RMState>.mapping(over: managers) { _ in RMState.working }),
                aState: .value(Dictionary<Manager, [Acceptor: AcceptedState]>.mapping(over: managers) { _ in
                Dictionary<Acceptor, AcceptedState>.mapping(over: acceptors) { _ in initial }
            }))

            Do(Action.Label.prepare, over: managers) { manager in
                Guard(machineState.rmState[manager] == RMState.working)
                machineState.rmState[manager].set(RMState.prepared)
                machineState.msgs.insert(Message.proposal(ins: manager, bal: 0, val: Outcome.prepared))
            }
            Do(Action.Label.abort, over: managers) { manager in
                Guard(machineState.rmState[manager] == RMState.working)
                machineState.rmState[manager].set(RMState.aborted)
                machineState.msgs.insert(Message.proposal(ins: manager, bal: 0, val: Outcome.aborted))
            }
            Do(Action.Label.receiveCommit, over: managers) { manager in
                Guard(machineState.msgs.contains(Message.commit))
                machineState.rmState[manager].set(RMState.committed)
            }
            Do(Action.Label.receiveAbort, over: managers) { manager in
                Guard(machineState.msgs.contains(Message.abort))
                machineState.rmState[manager].set(RMState.aborted)
            }
            Do(Action.Label.requestPromise, over: laterBallots, managers) { ballot, manager in
                machineState.msgs.insert(Message.prepare(ins: manager, bal: ballot))
            }
            Do(Action.Label.promise, over: acceptors) { acceptor in
                With(managers, laterBallots) { manager, ballot in
                    Guard(machineState.msgs.contains(Message.prepare(ins: manager, bal: ballot)))
                    Guard(machineState.aState[manager][acceptor].mbal < ballot)
                    machineState.msgs.insert(Message.promise(
                        ins: manager, mbal: ballot, bal: machineState.aState[manager][acceptor].bal,
                        val: machineState.aState[manager][acceptor].val, acc: acceptor))
                    machineState.aState[manager][acceptor].mbal.set(ballot)
                }
            }
            Do(Action.Label.propose, over: laterBallots, managers) { ballot, manager in
                Guard(!machineState.msgs.contains { m in isProposal(m, from: manager, at: ballot) })
                With(quorums) { quorum in
                    let replies = machineState.msgs.filter { m in isPromise(m, from: manager, at: ballot) }
                        .mapping { m in reply(m) }.filter { r in quorum.contains(r.acc) }
                    Guard(quorum.allSatisfy { acceptor in replies.contains { r in r.acc == acceptor } })
                    let value = If(replies.allSatisfy { r in r.bal == -1 }, then: Outcome.aborted, else:
                        Select(from: replies) { r in replies.allSatisfy { other in other.bal <= r.bal } }.val)
                    machineState.msgs.insert(Message.proposal(ins: manager, bal: ballot, val: value))
                }
            }
            Do(Action.Label.vote, over: acceptors) { acceptor in
                With(managers, ballots, outcomes) { manager, ballot, value in
                    Guard(machineState.msgs.contains(Message.proposal(ins: manager, bal: ballot, val: value)))
                    Guard(machineState.aState[manager][acceptor].mbal <= ballot)
                    machineState.aState[manager][acceptor].set(AcceptedState.expression(mbal: ballot, bal: ballot, val: value))
                    machineState.msgs.insert(Message.vote(acc: acceptor, ins: manager, bal: ballot, val: value))
                }
            }
            let prepared = managers.filter { manager in ballots.contains { ballot in quorums.contains { quorum in
                quorum.allSatisfy { acceptor in
                    machineState.msgs.contains(Message.vote(acc: acceptor, ins: manager, bal: ballot, val: Outcome.prepared)) }
            } } }
            let aborted = managers.filter { manager in ballots.contains { ballot in quorums.contains { quorum in
                quorum.allSatisfy { acceptor in
                    machineState.msgs.contains(Message.vote(acc: acceptor, ins: manager, bal: ballot, val: Outcome.aborted)) }
            } } }
            Do(Action.Label.decide) {
                Either {
                    When(managers.allSatisfy { manager in prepared.contains(manager) }) {
                        machineState.msgs.insert(Message.commit)
                    }
                    When(!aborted.isEmpty) { machineState.msgs.insert(Message.abort) }
                }
            }
            let states = RMState.all
            let previousBallots = IntRange(-1, through: 1)
            Invariant("PCTypeOK") {
                Functions(from: managers, to: states).contains(machineState.rmState)
                machineState.aState.keys == managers && managers.allSatisfy { manager in
                    machineState.aState[manager].keys == acceptors && acceptors.allSatisfy { acceptor in
                        let state = machineState.aState[manager][acceptor]
                        return ballots.contains(state.mbal) && previousBallots.contains(state.bal)
                    }
                }
                machineState.msgs.allSatisfy { m in isWellTyped(m) }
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
