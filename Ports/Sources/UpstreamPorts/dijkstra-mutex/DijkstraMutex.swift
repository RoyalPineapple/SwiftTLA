// Processes coordinate entry to a critical section using Dijkstra’s mutual exclusion algorithm.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/dijkstra-mutex/DijkstraMutex.tla

import SwiftTLA
import SwiftTLAMacros

/// Dijkstra's algorithm with the published three- and four-process populations.
///
/// `temp` begins as the upstream model's opaque `defaultInitValue`.
/// It then holds either the current owner or the set of peers still to
/// inspect. `OneOf` keeps that source-level TLA+ union explicit in Swift and
/// preserves its formal representation.
@TLAModel
package enum DijkstraMutexModel {
    package enum Process: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case one = "p1"
        case two = "p2"
        case three = "p3"
        case four = "p4"

        package static var defaultValue: Self { .one }
        package static let finiteValues = allCases

        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Configuration {
        @TLAName("Proc") package let processes: FormalSet<Process>
    }

    package struct State {
        @TLAName("b") package var outsideProtocol: FormalDictionary<Process, Bool>
        @TLAName("c") package var outsideFinalCheck: FormalDictionary<Process, Bool>
        @TLAName("k") package var preferredProcess: Process
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Li0") case announceIntent(process: Process)
        @TLAName("Li1") case checkTurn(process: Process)
        @TLAName("Li2") case withdrawClaim(process: Process)
        @TLAName("Li3a") case readOwner(process: Process)
        @TLAName("Li3b") case checkOwnerIntent(process: Process)
        @TLAName("Li3c") case takeTurn(process: Process)
        @TLAName("Li3d") case retryTurn(process: Process)
        @TLAName("Li4a") case beginPeerCheck(process: Process)
        @TLAName("Li4b") case checkNextPeer(process: Process)
        @TLAName("cs") case critical(process: Process)
        @TLAName("Li5") case releaseClaim(process: Process)
        @TLAName("Li6") case withdrawIntent(process: Process)
        @TLAName("ncs") case nonCritical(process: Process)
        case Terminating
    }

    /// The published model's value before a process first writes `temp`.
    /// It is distinct from every process and set value.
    enum TemporaryInitial: String, TLAValueType {
        case notAssigned = "defaultInitValue"

        static var defaultValue: Self { .notAssigned }
        var tlaValue: TLAValue { .constant(rawValue) }
    }

    private typealias ActiveTemporary = OneOf<Process, FormalSet<Process>>

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "DijkstraMutex") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            let flags = FormalDictionary<Process, Bool>.mapping(over: config.processes) { _ in true }
            let state = State.initially(in: scope,
                outsideProtocol: .value(flags), outsideFinalCheck: .value(flags),
                preferredProcess: .oneOf(config.processes))

            let NonCriticalMayStutter = FairnessProfile(excluding: [Action.Label.nonCritical])
            NonCriticalMayStutter
            Algorithm("Mutex") {
                Invariant("MutualExclusion") {
                    config.processes.allSatisfy { first in
                        config.processes.allSatisfy { second in
                            first == second || !(At(Action.Label.critical, first) && At(Action.Label.critical, second))
                        }
                    }
                }
                Each(config.processes, fairness: .weak) { (selfID: ProcessIdentifier<Process>, scope: ProcessScope) in
                    let temp = scope.localVar(initial: OneOf<TemporaryInitial, OneOf<Process, FormalSet<Process>>>.first(.notAssigned)
                    )

                    Do(Action.Label.announceIntent) {
                        state.outsideProtocol[selfID].set(false)
                    }

                    Do(Action.Label.checkTurn) {
                        If(state.preferredProcess != selfID) {
                            Goto(Action.Label.withdrawClaim)
                        } else: {
                            Goto(Action.Label.beginPeerCheck)
                        }
                    }

                    Do(Action.Label.withdrawClaim) {
                        state.outsideFinalCheck[selfID].set(true)
                    }

                    Do(Action.Label.readOwner) {
                        temp.set(OneOf<TemporaryInitial, OneOf<Process, FormalSet<Process>>>.second(
                                OneOf<Process, FormalSet<Process>>.first(state.preferredProcess.expr)
                            ))
                    }

                    Do(Action.Label.checkOwnerIntent) {
                        let active = temp.expr.assuming(ActiveTemporary.self)
                        let owner = active.assuming(Process.self)
                        If(state.outsideProtocol[owner]) {
                            Goto(Action.Label.takeTurn)
                        } else: {
                            Goto(Action.Label.retryTurn)
                        }
                    }

                    Do(Action.Label.takeTurn) {
                        state.preferredProcess.set(selfID.expr)
                    }

                    Do(Action.Label.retryTurn) {
                        Goto(Action.Label.checkTurn)
                    }

                    Do(Action.Label.beginPeerCheck) {
                        state.outsideFinalCheck[selfID].set(false)
                        temp.set(OneOf<TemporaryInitial, OneOf<Process, FormalSet<Process>>>.second(OneOf<Process, FormalSet<Process>>.second(
                                config.processes.removing(selfID)
                            )
                        ))
                    }

                    Do(Action.Label.checkNextPeer) {
                        let active = temp.expr.assuming(ActiveTemporary.self)
                        let remaining = active.assuming(FormalSet<Process>.self)
                        If(!remaining.isEmpty) {
                            With(remaining) { process in
                                temp.set(OneOf<TemporaryInitial, OneOf<Process, FormalSet<Process>>>.second(OneOf<Process, FormalSet<Process>>.second(
                                        remaining.removing(process)
                                    )
                                ))
                                If(!state.outsideFinalCheck[process]) {
                                    Goto(Action.Label.checkTurn)
                                } else: {
                                    Goto(Action.Label.checkNextPeer)
                                }
                            }
                        } else: {
                            Goto(Action.Label.critical)
                        }
                    }

                    Do(Action.Label.critical) { Skip() }
                    Do(Action.Label.releaseClaim) { state.outsideFinalCheck[selfID].set(true) }
                    Do(Action.Label.withdrawIntent) { state.outsideProtocol[selfID].set(true) }
                    Do(Action.Label.nonCritical) { Goto(Action.Label.announceIntent) }
                    LeadsTo("DeadlockFree", At(Action.Label.announceIntent, selfID),
                        config.processes.contains { member in At(Action.Label.critical, member) }
                    )
                    LeadsTo("StarvationFree", At(Action.Label.announceIntent, selfID), At(Action.Label.critical, selfID))
                    LeadsTo("DeadlockFreedom",
                        !At(Action.Label.releaseClaim, selfID) && !At(Action.Label.withdrawIntent, selfID) && !At(Action.Label.nonCritical, selfID),
                        config.processes.contains { member in At(Action.Label.critical, member) }
                    )
                }
            }
        }
    }
}
