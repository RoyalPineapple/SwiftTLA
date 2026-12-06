// Resource managers can prepare, commit, or abort a transaction under a shared decision rule.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/transaction_commit/TCommit.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TransactionCommitModel {
    package enum Manager: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case r1, r2, r3
        case ap1 = "r1_OF_RM", ap2 = "r2_OF_RM", ap3 = "r3_OF_RM"
        package static var defaultValue: Self { .r1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue {
            switch self {
            case .r1, .r2, .r3: .constant(rawValue)
            case .ap1, .ap2, .ap3: .string(rawValue)
            }
        }
    }

    package enum Phase: String, CaseIterable, TLAValueType, FormalCollectionElement {
        case working, prepared, committed, aborted
        package static var defaultValue: Self { .working }
    }

    package struct State {
        @TLAName("rmState") package var resourceManagerStates: FormalDictionary<Manager, Phase>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Prepare") case prepare(manager: Manager)
        @TLAName("Decide") case commitOrAbort(manager: Manager)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TCommit") { (scope: SpecificationScope) in
            let resourceManagers = scope.parameter(tlaName: "RM", as: Set<Manager>.self, in: Set<Set<Manager>>([
                Set<Manager>([]), Set([.r1]), Set([.r2]), Set([.r3]),
                Set([.r1, .r2]), Set([.r1, .r3]), Set([.r2, .r3]),
                Set([.r1, .r2, .r3]), Set([.ap1, .ap2, .ap3])
            ]))
            let state = State.initially(in: scope,
                resourceManagerStates: .value(FormalDictionary<Manager, Phase>.mapping(over: resourceManagers) { _ in Phase.working }))
            let canCommit = resourceManagers.allSatisfy { manager in
                state.resourceManagerStates[manager] == Phase.prepared || state.resourceManagerStates[manager] == Phase.committed
            }
            let noManagerHasCommitted = !resourceManagers.contains { manager in state.resourceManagerStates[manager] == Phase.committed }

            Do(Action.Label.prepare, over: resourceManagers) { manager in
                Guard(state.resourceManagerStates[manager] == Phase.working)
                state.resourceManagerStates[manager].set(Phase.prepared)
            }
            Do(Action.Label.commitOrAbort, over: resourceManagers) { manager in
                Either {
                    When(state.resourceManagerStates[manager] == Phase.prepared && canCommit) {
                        state.resourceManagerStates[manager].set(Phase.committed)
                    }
                    When((state.resourceManagerStates[manager] == Phase.working || state.resourceManagerStates[manager] == Phase.prepared) && noManagerHasCommitted) {
                        state.resourceManagerStates[manager].set(Phase.aborted)
                    }
                }
            }

            Invariant("TCTypeOK") {
                Functions(from: resourceManagers, to: SetExpr<Phase>.literal(.working, .prepared, .committed, .aborted)).contains(state.resourceManagerStates)
            }
            Invariant("TCConsistent") {
                noManagerHasCommitted || !resourceManagers.contains { manager in state.resourceManagerStates[manager] == Phase.aborted }
            }
        }
    }
}

package enum TransactionCommitChecks {
    package typealias Run = TransactionCommitModel.Machine.ValidationScenario

    package static var threeManagers: Run {
        get throws {
            try .run("threeManagers",
                     configuration: .init(resourceManagers: [.r1, .r2, .r3]),
                     checking: [.TCTypeOK, .TCConsistent],
                     deadlock: nil)
        }
    }

    package static var aptCommit: Run {
        get throws {
            try .run("APTCommit",
                     configuration: .init(resourceManagers: [.ap1, .ap2, .ap3]),
                     checking: [.TCTypeOK, .TCConsistent],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [threeManagers, aptCommit] } }
}
