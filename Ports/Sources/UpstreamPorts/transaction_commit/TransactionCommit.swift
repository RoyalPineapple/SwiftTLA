// Resource managers can prepare, commit, or abort a transaction under a shared decision rule.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/transaction_commit/TCommit.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TransactionCommitModel {
    package enum Manager: String, CaseIterable {
        case r1, r2, r3
        case ap1 = "r1_OF_RM", ap2 = "r2_OF_RM", ap3 = "r3_OF_RM"
        package var tlaValue: TLAValue {
            switch self {
            case .r1, .r2, .r3: .constant(rawValue)
            case .ap1, .ap2, .ap3: .string(rawValue)
            }
        }
    }

    package enum Phase: String, CaseIterable {
        case working, prepared, committed, aborted
    }

    @TLAName("RM") package let resourceManagers: Set<Manager>

    @TLAName("rmState") private(set) package var resourceManagerStates: [Manager: Phase]

    init(resourceManagers: Set<Manager>) {
        self.resourceManagers = resourceManagers
        resourceManagerStates = Dictionary(uniqueKeysWithValues: resourceManagers.map { manager in (manager, Phase.working) })
    }

    var canCommit: Bool {
        resourceManagers.allSatisfy { manager in
            resourceManagerStates[manager]! == .prepared || resourceManagerStates[manager]! == .committed
        }
    }

    var noManagerHasCommitted: Bool {
        !resourceManagers.contains { manager in resourceManagerStates[manager]! == .committed }
    }

    @TLAName("Prepare") @Action mutating func prepare(manager: Manager) throws {
        try #when(resourceManagers.contains(manager))
        try #when(resourceManagerStates[manager]! == .working)
        resourceManagerStates[manager] = .prepared
    }

    @TLAName("Decide") @Action mutating func commitOrAbort(manager: Manager) throws {
        try #when(resourceManagers.contains(manager))
        if try #oneOf([true, false]) {
            try #when(resourceManagerStates[manager]! == .prepared && canCommit)
            resourceManagerStates[manager] = .committed
        } else {
            try #when((resourceManagerStates[manager]! == .working || resourceManagerStates[manager]! == .prepared)
                && noManagerHasCommitted)
            resourceManagerStates[manager] = .aborted
        }
    }

    @TLAName("TCTypeOK") @Invariant var typeOK: Bool {
        Set(resourceManagerStates.keys) == resourceManagers
            && resourceManagers.allSatisfy { manager in
                Set<Phase>([.working, .prepared, .committed, .aborted]).contains(resourceManagerStates[manager]!)
            }
    }

    @TLAName("TCConsistent") @Invariant var consistent: Bool {
        noManagerHasCommitted || !resourceManagers.contains { manager in resourceManagerStates[manager]! == .aborted }
    }
}

package enum TransactionCommitChecks {
    package typealias Run = TransactionCommitModel.Machine.ValidationScenario

    package static let threeManagers = run("threeManagers", .init(resourceManagers: [.r1, .r2, .r3]))
    package static let aptCommit = run("APTCommit", .init(resourceManagers: [.ap1, .ap2, .ap3]))
    package static let oneManager = run("OneManager", .init(resourceManagers: [.r1]))
    package static let oneAPManager = run("OneAPManager", .init(resourceManagers: [.ap1]))
    package static let scenarios = [threeManagers, aptCommit, oneManager, oneAPManager]

    private static func run(_ name: String, _ configuration: TransactionCommitModel.Machine.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TCTypeOK, .TCConsistent], deadlock: nil)
    }
}
