// A backup transaction manager can take over the decision in a two-phase commit protocol.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/transaction_commit/2PCwithBTM.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BackupTransactionManagerModel {
    package enum Manager: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case rm1, rm2, rm3
        package static var defaultValue: Self { .rm1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum Phase: String, CaseIterable, FormalCollectionElement {
        case working, prepared, committed, aborted, failed
    }
    package enum Decision: String, CaseIterable {
        case undecided = "init"
        case commit, abort, hidden
    }
    package struct State {
        @TLAName("rmState") package var resourceManagerStates: FormalDictionary<Manager, Phase>
        @TLAName("tmState") package var coordinatorDecision: Decision
    }

    package enum Action: Hashable, Sendable {
        @TLAName("RS") case prepareDecideOrFail(process: Manager)
        @TLAName("TS") case choosePrimaryDecision
        @TLAName("TC") case recordPrimaryCommit
        @TLAName("F1") case finishAfterCommit
        @TLAName("TA") case recordPrimaryAbort
        @TLAName("F2") case finishAfterAbort
        @TLAName("BTS") case recoverHiddenDecision
        @TLAName("BTC") case recordBackupCommit
        @TLAName("BTA") case recordBackupAbort
        case Terminating
    }

    package struct Configuration {
        @TLAName("RM") package let resourceManagers: FormalSet<Manager>
        @TLAName("RMMAYFAIL") package let resourceManagersMayFail: Bool
        @TLAName("TMMAYFAIL") package let transactionManagerMayFail: Bool
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "BackupTransactionManager") { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                resourceManagerStates: .value(FormalDictionary<Manager, Phase>.mapping(over: config.resourceManagers) { _ in Phase.working }),
                coordinatorDecision: .value(Decision.undecided))
            Algorithm("protocolSteps") {
                let anyCommitted = config.resourceManagers.contains { manager in state.resourceManagerStates[manager] == Phase.committed }
                let canCommit = config.resourceManagers.allSatisfy { manager in state.resourceManagerStates[manager] == Phase.prepared } || anyCommitted
                let canAbort = config.resourceManagers.contains { manager in
                    state.resourceManagerStates[manager] == Phase.aborted || state.resourceManagerStates[manager] == Phase.failed
                } && !anyCommitted

                Each(config.resourceManagers, fairness: .weak) { manager in
                    While(Action.Label.prepareDecideOrFail, state.resourceManagerStates[manager] == Phase.working || state.resourceManagerStates[manager] == Phase.prepared) {
                        Either {
                            When(state.resourceManagerStates[manager] == Phase.working) { state.resourceManagerStates[manager].set(Phase.prepared) }
                            When(state.coordinatorDecision == Decision.commit) { state.resourceManagerStates[manager].set(Phase.committed) }
                            When(state.resourceManagerStates[manager] == Phase.working || state.coordinatorDecision == Decision.abort) {
                                state.resourceManagerStates[manager].set(Phase.aborted)
                            }
                            When(true) {
                                If(config.resourceManagersMayFail && !config.resourceManagers.contains { other in state.resourceManagerStates[other] == Phase.failed }) {
                                    state.resourceManagerStates[manager].set(Phase.failed)
                                }
                            }
                        }
                    }
                }

                Process(id: 0, fairness: .weak) {
                    Do(Action.Label.choosePrimaryDecision) {
                        Either {
                            When(canCommit) { Goto(Action.Label.recordPrimaryCommit) }
                            When(canAbort) { Goto(Action.Label.recordPrimaryAbort) }
                        }
                    }
                    Do(Action.Label.recordPrimaryCommit) { state.coordinatorDecision.set(Decision.commit) }
                    Do(Action.Label.finishAfterCommit) {
                        If(config.transactionManagerMayFail) { state.coordinatorDecision.set(Decision.hidden) }
                        Stop()
                    }
                    Do(Action.Label.recordPrimaryAbort) { state.coordinatorDecision.set(Decision.abort) }
                    Do(Action.Label.finishAfterAbort) {
                        If(config.transactionManagerMayFail) { state.coordinatorDecision.set(Decision.hidden) }
                    }
                }

                Process(id: 10, fairness: .weak) {
                    Do(Action.Label.recoverHiddenDecision) {
                        Guard(state.coordinatorDecision == Decision.hidden)
                        Either {
                            When(canCommit) { Goto(Action.Label.recordBackupCommit) }
                            When(canAbort) { Goto(Action.Label.recordBackupAbort) }
                        }
                    }
                    Do(Action.Label.recordBackupCommit) {
                        state.coordinatorDecision.set(Decision.commit)
                        Stop()
                    }
                    Do(Action.Label.recordBackupAbort) { state.coordinatorDecision.set(Decision.abort) }
                }

                Invariant("TypeOK") {
                    Functions(from: config.resourceManagers, to: SetExpr<Phase>.literal(.working, .prepared, .committed, .aborted, .failed)).contains(state.resourceManagerStates)
                    SetExpr<Decision>.literal(.undecided, .commit, .abort, .hidden).contains(state.coordinatorDecision)
                }
                Invariant("Consistency") { !anyCommitted || !config.resourceManagers.contains { manager in state.resourceManagerStates[manager] == Phase.aborted } }
                Eventually("Termination", config.resourceManagers.allSatisfy { manager in Finished(manager) } && Finished(0) && Finished(10))
            }
        }
    }
}

package enum BackupTransactionManagerChecks {
    package typealias Run = BackupTransactionManagerModel.Machine.ValidationScenario

    package static let threeManagers = run("threeManagers", .init(resourceManagers: [.rm1, .rm2, .rm3], resourceManagersMayFail: true, transactionManagerMayFail: true))
    package static let oneManager = run("OneManager", .init(resourceManagers: [.rm2], resourceManagersMayFail: true, transactionManagerMayFail: true))
    package static let scenarios = [threeManagers, oneManager]

    private static func run(_ name: String, _ configuration: BackupTransactionManagerModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeOK, .Consistency])
    }
}
