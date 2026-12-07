// A replicated log coordinates checkpoint leases. A second configuration deliberately replaces a lease too soon.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/CheckpointCoordination/CheckpointCoordination.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum CheckpointCoordinationModel {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, n3, noNode = "NoNode"
        package static var defaultValue: Self { .noNode }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum EmptyLease: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case none = "NoCheckpointLease"
        package static var defaultValue: Self { .none }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct CheckpointLease: Hashable, Sendable, FormalCollectionElement {
        package let node: Member
        package let counter: Int
    }
    package struct LogCheckpoint: Hashable, Sendable, FormalCollectionElement {
        package let log: [Member]
        package let counter: Int
    }
    package typealias Lease = OneOf<CheckpointLease, EmptyLease>
    package typealias Link = Pair<Member, Member>
    package struct Configuration {
        @TLAName("Node") @TLADomain(FormalSet<FormalSet<Member>>([FormalSet<Member>([Member.n1, Member.n2, Member.n3])])) package let node: FormalSet<Member>
        @TLAName("Majority") @TLADomain(IntRange(2, through: 2)) package let majority: Int
        @TLAName("MaxLog") @TLADomain(IntRange(3, through: 3)) package let maxLog: Int
        @TLAName("MaxNat") @TLADomain(IntRange(5, through: 5)) package let maxNat: Int
        @TLADomain(Set<Bool>([false, true])) package let incorrectlyReplaceLeaderLease: Bool
    }

    package struct State {
        @TLAName("IsNodeUp") package var isNodeUp: FormalDictionary<Member, Bool>
        @TLAName("NetworkPath") package var networkPath: FormalDictionary<Link, Bool>
        @TLAName("Leader") package var leader: Member = Member.noNode
        @TLAName("ReplicatedLog") package var replicatedLog: FormalDictionary<Member, [Member]>
        @TLAName("ExecutionCounter") package var executionCounter: FormalDictionary<Member, Int>
        @TLAName("LastVotePayload") package var lastVotePayload: FormalDictionary<Member, Int>
        @TLAName("CurrentLease") package var currentLease: Dictionary<Member, Lease>
        @TLAName("CanTakeCheckpoint") package var canTakeCheckpoint: FormalDictionary<Member, Bool>
        @TLAName("IsTakingCheckpoint") package var isTakingCheckpoint: FormalDictionary<Member, Bool>
        @TLAName("TimeoutCounter") package var timeoutCounter: Int = 1
        @TLAName("LatestCheckpoint") package var latestCheckpoint: LogCheckpoint
    }

    package enum Action: Hashable, Sendable {
        @TLAName("NodeFailure") case nodeFailure(n: Member)
        @TLAName("NodeRecovery") case nodeRecovery(n: Member)
        @TLAName("NetworkFailure") case networkFailure(src: Member, dst: Member)
        @TLAName("NetworkRecovery") case networkRecovery(src: Member, dst: Member)
        @TLAName("StartCheckpoint") case start(n: Member)
        @TLAName("ElectLeader") case electLeader(n: Member)
        @TLAName("SendReplicatedRequest") case send(prospect: Member)
        @TLAName("PropagateReplicatedRequest") case propagate(src: Member, dst: Member)
        @TLAName("ProcessReplicatedRequest") case process(n: Member)
        @TLAName("FinishCheckpoint") case finish(n: Member)
        @TLAName("TriggerTimeout") case timeout
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCCheckpointCoordination") { (scope: SpecificationScope, config: Configuration.Fields) in
            let members = config.node
            let majoritySize = config.majority
            let maxLog = config.maxLog
            let maxNat = config.maxNat
            let _ = maxNat
            let incorrectlyReplaceLeaderLease = config.incorrectlyReplaceLeaderLease
            let NoNode = Member.noNode
            let noLease: Expr<Lease> = Lease.second(EmptyLease.none.expr)
            let links = members.flatMapping { (from: WithValue<Member>) in
                members.mapping { (to: WithValue<Member>) in Pair<Member, Member>.literal(from, to) }
            }
            let blank = SequenceMapping(length: maxLog) { _ in Member.noNode.expr }
            let state = State.initially(in: scope,
                isNodeUp: .value(FormalDictionary<Member, Bool>.mapping(over: members) { _ in true }),
                networkPath: .value(FormalDictionary<Link, Bool>.mapping(over: links) { _ in true }),
                replicatedLog: .value(FormalDictionary<Member, [Member]>.mapping(over: members) { _ in blank }),
                executionCounter: .value(FormalDictionary<Member, Int>.mapping(over: members) { _ in 1 }),
                lastVotePayload: .value(FormalDictionary<Member, Int>.mapping(over: members) { _ in 1 }),
                currentLease: .value(Dictionary<Member, Lease>.mapping(over: members) { _ in noLease }),
                canTakeCheckpoint: .value(FormalDictionary<Member, Bool>.mapping(over: members) { _ in false }),
                isTakingCheckpoint: .value(FormalDictionary<Member, Bool>.mapping(over: members) { _ in false }),
                latestCheckpoint: .value(LogCheckpoint.expression(log: blank, counter: 1)))

            let oneWay = FormalDictionary<Link, Bool>.mapping(over: links) { link in
                state.isNodeUp[link.first()] && state.isNodeUp[link.second()] && state.networkPath[link]
            }
            let connected = FormalDictionary<Link, Bool>.mapping(over: links) { link in
                oneWay[link] && oneWay[Pair<Member, Member>.literal(link.second(), link.first())]
            }
            let quorum = FormalDictionary<Member, Bool>.mapping(over: members) { leader in
                state.isNodeUp[leader] && members.filter { n in connected[Pair<Member, Member>.literal(leader, n)] }.count >= majoritySize
            }
            let indices = IntRange(1, through: maxLog)
            let openIndices = indices.filter { i in
                members.allSatisfy { n in i > state.replicatedLog[n].count || state.replicatedLog[n].at(i) == NoNode }
            }
            let firstOpen = Select(from: openIndices) { i in openIndices.allSatisfy { other in i <= other } }

            Do(Action.Label.nodeFailure, over: members) { n in
                state.isNodeUp[n].set(false)
                If(n == state.leader) { state.leader.set(NoNode) }
                state.executionCounter[n].set(1)
                state.lastVotePayload[n].set(1)
                state.currentLease[n].set(noLease)
                state.canTakeCheckpoint[n].set(false)
                state.isTakingCheckpoint[n].set(false)
            }
            let recover = Do(Action.Label.nodeRecovery, over: members) { n in
                Guard(!state.isNodeUp[n])
                state.isNodeUp[n].set(true)
                let saved = state.latestCheckpoint.log.prefix(length: state.latestCheckpoint.counter - 1)
                let remaining = If(state.replicatedLog[n].count < state.latestCheckpoint.counter, then: 0,
                                   else: state.replicatedLog[n].count - state.latestCheckpoint.counter + 1)
                state.replicatedLog[n].set(saved.concatenating(SequenceMapping(length: remaining) { i in
                    state.replicatedLog[n].at(state.latestCheckpoint.counter + i - 1)
                }))
                state.executionCounter[n].set(state.latestCheckpoint.counter)
                state.lastVotePayload[n].set(1)
                state.currentLease[n].set(noLease)
                state.canTakeCheckpoint[n].set(false)
                state.isTakingCheckpoint[n].set(false)
            }
            Do(Action.Label.networkFailure, over: members, members) { src, dst in
                Guard(src != dst)
                state.networkPath[Pair<Member, Member>.literal(src, dst)].set(false)
            }
            let networkRecovery = Do(Action.Label.networkRecovery, over: members, members) { src, dst in
                state.networkPath[Pair<Member, Member>.literal(src, dst)].set(true)
            }
            let start = Do(Action.Label.start, over: members) { n in
                Guard(state.canTakeCheckpoint[n])
                state.isTakingCheckpoint[n].set(true)
            }
            let elect = Do(Action.Label.electLeader, over: members) { n in
                Guard(state.leader == NoNode && state.isNodeUp[n] && !state.isTakingCheckpoint[n] && quorum[n])
                Guard(state.executionCounter[n] == firstOpen)
                state.leader.set(n)
                state.canTakeCheckpoint[n].set(false)
            }
            let send = Do(Action.Label.send, over: members) { prospect in
                Guard(state.leader != NoNode && quorum[state.leader] && state.leader != prospect && connected[Pair<Member, Member>.literal(state.leader, prospect)])
                let lease = state.currentLease[state.leader]
                Guard(lease == noLease || lease.assuming(CheckpointLease.self).counter < state.timeoutCounter ||
                     (connected[Pair<Member, Member>.literal(state.leader, lease.assuming(CheckpointLease.self).node)] &&
                      lease.assuming(CheckpointLease.self).counter < state.lastVotePayload[lease.assuming(CheckpointLease.self).node]) ||
                     (incorrectlyReplaceLeaderLease && lease.assuming(CheckpointLease.self).node == state.leader))
                Let(firstOpen) { index in
                    state.replicatedLog.set(FormalDictionary<Member, [Member]>.mapping(over: members) { n in
                        If(oneWay[Pair<Member, Member>.literal(state.leader, n)], then: SequenceMapping(length: maxLog) { i in
                            If(i == index, then: prospect.expr,
                               else: If(i <= state.replicatedLog[n].count, then: state.replicatedLog[n].at(i), else: NoNode))
                        }, else: state.replicatedLog[n])
                    })
                    state.currentLease[state.leader].set(Lease.first(CheckpointLease.expression(node: prospect, counter: index)))
                }
            }
            let propagate = Do(Action.Label.propagate, over: members, members) { src, dst in
                Guard(oneWay[Pair<Member, Member>.literal(src, dst)])
                state.replicatedLog[dst].set(SequenceMapping(length: maxLog) { i in
                    If(i <= state.replicatedLog[dst].count && state.replicatedLog[dst].at(i) != NoNode,
                       then: state.replicatedLog[dst].at(i),
                       else: If(i <= state.replicatedLog[src].count, then: state.replicatedLog[src].at(i), else: NoNode))
                })
            }
            let process = Do(Action.Label.process, over: members) { n in
                Guard(state.isNodeUp[n] && !state.isTakingCheckpoint[n])
                Let(state.executionCounter[n]) { i in
                    Guard(i >= 1 && i <= state.replicatedLog[n].count && state.replicatedLog[n].at(i) != NoNode)
                    let request = state.replicatedLog[n].at(i)
                    state.canTakeCheckpoint[n].set(state.leader != n && n == request && i >= state.timeoutCounter)
                    If(n != state.leader) {
                        state.currentLease[n].set(If(i < state.timeoutCounter, then: noLease,
                            else: Lease.first(CheckpointLease.expression(node: request, counter: i))))
                    }
                    state.executionCounter[n].set(i + 1)
                }
            }
            let finish = Do(Action.Label.finish, over: members) { n in
                Guard(state.isTakingCheckpoint[n])
                state.lastVotePayload[n].set(state.executionCounter[n])
                state.currentLease[n].set(noLease)
                state.canTakeCheckpoint[n].set(false)
                state.isTakingCheckpoint[n].set(false)
                state.latestCheckpoint.set(LogCheckpoint.expression(log: state.replicatedLog[n].prefix(length: state.executionCounter[n] - 1),
                                                              counter: state.executionCounter[n]))
            }
            Do(Action.Label.timeout) {
                Guard(members.contains { n in
                    state.timeoutCounter >= 1 && state.timeoutCounter <= state.replicatedLog[n].count && state.replicatedLog[n].at(state.timeoutCounter) != NoNode
                })
                state.canTakeCheckpoint.set(FormalDictionary<Member, Bool>.mapping(over: members) { n in
                    state.canTakeCheckpoint[n] && state.currentLease[n].assuming(CheckpointLease.self).counter > state.timeoutCounter
                })
                state.isTakingCheckpoint.set(FormalDictionary<Member, Bool>.mapping(over: members) { n in
                    state.isTakingCheckpoint[n] && state.currentLease[n].assuming(CheckpointLease.self).counter > state.timeoutCounter
                })
                state.timeoutCounter += 1
            }
            WeakFairness(each: recover)
            WeakFairness(each: networkRecovery)
            StrongFairness(each: elect)
            StrongFairness(each: send)
            StrongFairness(each: propagate)
            StrongFairness(each: process)
            StrongFairness(each: start)
            StrongFairness(each: finish)

            Constraint(!openIndices.isEmpty)
            let logValues = members.inserting(NoNode)
            let logs = Sequences(of: logValues)
            Invariant("TypeInvariant") {
                state.isNodeUp.keys == members && state.networkPath.keys == links && logValues.contains(state.leader)
                state.replicatedLog.keys == members && members.allSatisfy { n in logs.contains(state.replicatedLog[n]) }
                Functions(from: members, to: indices).contains(state.executionCounter)
                Functions(from: members, to: indices).contains(state.lastVotePayload)
                state.currentLease.keys == members && members.allSatisfy { n in
                    state.currentLease[n] == noLease || (members.contains(state.currentLease[n].assuming(CheckpointLease.self).node)
                        && indices.contains(state.currentLease[n].assuming(CheckpointLease.self).counter))
                }
                state.canTakeCheckpoint.keys == members && state.isTakingCheckpoint.keys == members
                indices.contains(state.timeoutCounter) && indices.contains(state.latestCheckpoint.counter) && logs.contains(state.latestCheckpoint.log)
            }
            Invariant("SafetyInvariant") {
                state.leader == NoNode || (!state.canTakeCheckpoint[state.leader] && !state.isTakingCheckpoint[state.leader] &&
                    members.allSatisfy { n in
                        (!state.canTakeCheckpoint[n] && !state.isTakingCheckpoint[n]) ||
                        (state.currentLease[state.leader] != noLease && state.currentLease[state.leader].assuming(CheckpointLease.self).node == n)
                    })
                members.filter { n in state.canTakeCheckpoint[n] }.count <= 1
                members.filter { n in state.isTakingCheckpoint[n] }.count <= 1
                members.allSatisfy { n in
                    (!state.isTakingCheckpoint[n] || state.canTakeCheckpoint[n]) &&
                    (!state.canTakeCheckpoint[n] || (state.currentLease[n] != noLease &&
                        state.currentLease[n].assuming(CheckpointLease.self).node == n &&
                        state.currentLease[n].assuming(CheckpointLease.self).counter >= state.timeoutCounter))
                }
                indices.allSatisfy { i in
                    members.allSatisfy { a in members.allSatisfy { b in
                        i > state.replicatedLog[a].count || i > state.replicatedLog[b].count ||
                        state.replicatedLog[a].at(i) == NoNode || state.replicatedLog[b].at(i) == NoNode ||
                        state.replicatedLog[a].at(i) == state.replicatedLog[b].at(i)
                    } }
                }
            }

            let NodeSymmetry = Symmetry(members)
            NodeSymmetry
        }
    }
}

package enum CheckpointCoordinationChecks {
    package typealias Run = CheckpointCoordinationModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(node: [.n1, .n2, .n3], majority: 2, maxLog: 3, maxNat: 5, incorrectlyReplaceLeaderLease: false),
                     checking: [.TypeInvariant, .SafetyInvariant],
                     symmetry: .NodeSymmetry)
        }
    }

    package static var incorrectLease: Run {
        get throws {
            try .run("IncorrectLease",
                     configuration: .init(node: [.n1, .n2, .n3], majority: 2, maxLog: 3, maxNat: 5, incorrectlyReplaceLeaderLease: true),
                     checking: [.TypeInvariant],
                     expectingViolations: [.SafetyInvariant],
                     symmetry: .NodeSymmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, incorrectLease] } }
}
