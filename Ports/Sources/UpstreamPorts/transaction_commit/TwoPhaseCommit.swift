// A transaction manager collects prepared messages and tells the participants to commit or
// abort.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/transaction_commit/TwoPhase.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TwoPhaseCommitModel {
    package enum Manager: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case r1, r2, r3
        package static var defaultValue: Self { .r1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Phase: String, CaseIterable, FormalCollectionElement {
        case working, prepared, committed, aborted
    }

    package enum Coordinator: String, CaseIterable, Sendable {
        case undecided = "init"
        case committed, aborted
    }

    package enum MessageKind: String, CaseIterable, Sendable {
        case prepared = "Prepared"
        case commit = "Commit"
        case abort = "Abort"
    }

    package struct Prepared: Hashable, Sendable {
        package let type: MessageKind
        package let rm: Manager
    }

    package struct Broadcast: Hashable, Sendable {
        package let type: MessageKind
    }

    package typealias Message = OneOf<Prepared, Broadcast>

    package struct State {
        @TLAName("rmState") package var resourceManagerStates: FormalDictionary<Manager, Phase>
        @TLAName("tmState") package var coordinatorState: Coordinator = Coordinator.undecided
        @TLAName("tmPrepared") package var preparedManagers: FormalSet<Manager>
        @TLAName("msgs") package var messages: FormalSet<Message>
    }

    package struct Configuration {
        @TLAName("RM") package let resourceManagers: FormalSet<Manager>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("TMRcvPrepared") case recordPreparedManager(manager: Manager)
        @TLAName("TMCommit") case broadcastCommit
        @TLAName("TMAbort") case broadcastAbort
        @TLAName("RMPrepare") case prepareAndNotifyCoordinator(manager: Manager)
        @TLAName("RMChooseToAbort") case abortLocally(manager: Manager)
        @TLAName("RMRcvCommitMsg") case applyCommitMessage(manager: Manager)
        @TLAName("RMRcvAbortMsg") case applyAbortMessage(manager: Manager)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "TwoPhase") { (scope: SpecificationScope, config: Configuration.Fields) in
            let resourceManagers = config.resourceManagers
            let state = State.initially(in: scope,
                resourceManagerStates: .value(FormalDictionary<Manager, Phase>.mapping(over: resourceManagers) { _ in Phase.working }),
                preparedManagers: .value(FormalSet<Manager>()), messages: .value(FormalSet<Message>()))
            let commitMessage: Message = Message.second(Broadcast(type: MessageKind.commit))
            let abortMessage: Message = Message.second(Broadcast(type: MessageKind.abort))

            Do(Action.Label.recordPreparedManager, over: resourceManagers) { manager in
                Guard(state.coordinatorState == Coordinator.undecided)
                Guard(state.messages.contains(Message.first(Prepared.expression(type: MessageKind.prepared, rm: manager))))
                state.preparedManagers.insert(manager)
            }
            Do(Action.Label.broadcastCommit, when: state.coordinatorState == Coordinator.undecided && state.preparedManagers == resourceManagers) {
                state.coordinatorState.set(Coordinator.committed)
                state.messages.insert(commitMessage)
            }
            Do(Action.Label.broadcastAbort, when: state.coordinatorState == Coordinator.undecided) {
                state.coordinatorState.set(Coordinator.aborted)
                state.messages.insert(abortMessage)
            }
            Do(Action.Label.prepareAndNotifyCoordinator, over: resourceManagers) { manager in
                Guard(state.resourceManagerStates[manager] == Phase.working)
                state.resourceManagerStates[manager].set(Phase.prepared)
                state.messages.insert(Message.first(Prepared.expression(type: MessageKind.prepared, rm: manager)))
            }
            Do(Action.Label.abortLocally, over: resourceManagers) { manager in
                Guard(state.resourceManagerStates[manager] == Phase.working)
                state.resourceManagerStates[manager].set(Phase.aborted)
            }
            Do(Action.Label.applyCommitMessage, over: resourceManagers) { manager in
                Guard(state.messages.contains(commitMessage))
                state.resourceManagerStates[manager].set(Phase.committed)
            }
            Do(Action.Label.applyAbortMessage, over: resourceManagers) { manager in
                Guard(state.messages.contains(abortMessage))
                state.resourceManagerStates[manager].set(Phase.aborted)
            }

            Invariant("TPTypeOK") {
                Functions(from: resourceManagers, to: SetExpr<Phase>.literal(.working, .prepared, .committed, .aborted)).contains(state.resourceManagerStates)
                SetExpr<Coordinator>.literal(.undecided, .committed, .aborted).contains(state.coordinatorState)
                state.preparedManagers.isSubset(of: resourceManagers)
                state.messages.allSatisfy { message in
                    message == commitMessage || message == abortMessage || resourceManagers.contains { manager in
                        message == Message.first(Prepared.expression(type: MessageKind.prepared, rm: manager))
                    }
                }
            }
        }
    }
}

package enum TwoPhaseCommitChecks {
    package typealias Run = TwoPhaseCommitModel.Machine.ValidationScenario

    package static let threeManagers = Run.run("threeManagers",
        configuration: .init(resourceManagers: [.r1, .r2, .r3]), checking: [.TPTypeOK])
    package static let singleManager = Run.run("SingleManager",
        configuration: .init(resourceManagers: [.r2]), checking: [.TPTypeOK])
}
