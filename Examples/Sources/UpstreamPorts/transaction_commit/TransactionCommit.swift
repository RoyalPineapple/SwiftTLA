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

    @TLAName("rmState") private(set) package var resourceManagerStates: TotalMap<Manager, Phase>

    init(resourceManagers: Set<Manager>) {
        self.resourceManagers = resourceManagers
        resourceManagerStates = TotalMap(keys: resourceManagers, repeating: Phase.working)
    }

    var canCommit: Bool {
        resourceManagerStates.values.allSatisfy { $0 == .prepared || $0 == .committed }
    }

    var noManagerHasCommitted: Bool {
        !resourceManagerStates.values.contains(.committed)
    }

    @TLAName("Prepare") @Action mutating func prepare(@In(\Self.resourceManagers) manager: Manager) throws {
        try #when(resourceManagerStates[manager] == .working)
        resourceManagerStates[manager] = .prepared
    }

    @TLAName("Decide") @Action mutating func commitOrAbort(@In(\Self.resourceManagers) manager: Manager) throws {
        if try #oneOf([true, false]) {
            try #when(resourceManagerStates[manager] == .prepared && canCommit)
            resourceManagerStates[manager] = .committed
        } else {
            try #when((resourceManagerStates[manager] == .working || resourceManagerStates[manager] == .prepared)
                && noManagerHasCommitted)
            resourceManagerStates[manager] = .aborted
        }
    }

    @TLAName("TCTypeOK") @Invariant var typeOK: Bool {
        Set(resourceManagerStates.keys) == resourceManagers
    }

    @TLAName("TCConsistent") @Invariant var consistent: Bool {
        noManagerHasCommitted || !resourceManagerStates.values.contains(.aborted)
    }
}
