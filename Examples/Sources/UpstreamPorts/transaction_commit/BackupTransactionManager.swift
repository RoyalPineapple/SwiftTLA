// A backup transaction manager can take over the decision in a two-phase commit protocol.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/transaction_commit/2PCwithBTM.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("BackupTransactionManager") @TLAModel
package struct BackupTransactionManagerModel {
    package enum Manager: CaseIterable {
        case rm1, rm2, rm3
    }

    package enum Phase: String, CaseIterable {
        case working, prepared, committed, aborted, failed
    }

    package enum Decision: String, CaseIterable {
        case undecided = "init"
        case commit, abort, hidden
    }

    enum ManagerMove: CaseIterable { case prepare, commit, abort, fail }

    @TLAName("RM") package let resourceManagers: Set<Manager>
    @TLAName("RMMAYFAIL") package let resourceManagersMayFail: Bool
    @TLAName("TMMAYFAIL") package let transactionManagerMayFail: Bool

    @TLAName("rmState") private(set) package var resourceManagerStates: TotalMap<Manager, Phase>
    @TLAName("tmState") private(set) package var coordinatorDecision: Decision = .undecided

    var anyCommitted: Bool { resourceManagerStates.values.contains(.committed) }
    var canCommit: Bool { anyCommitted || resourceManagerStates.values.allSatisfy { $0 == .prepared } }
    var canAbort: Bool {
        !anyCommitted && resourceManagerStates.values.contains { $0 == .aborted || $0 == .failed }
    }
    var finished: Bool {
        resourceManagers.allSatisfy { manager in position.resourceManager[manager] == .finished }
            && position.transactionManager == .finished && position.backupManager == .finished
    }

    init(resourceManagers: Set<Manager>, resourceManagersMayFail: Bool, transactionManagerMayFail: Bool) {
        self.resourceManagers = resourceManagers
        self.resourceManagersMayFail = resourceManagersMayFail
        self.transactionManagerMayFail = transactionManagerMayFail
        resourceManagerStates = TotalMap(keys: resourceManagers, repeating: Phase.working)
    }

    @TLAName("RManager") @Process
    private static func resourceManager(@In(\Self.resourceManagers) id: Manager) async throws {
        while try await prepareDecideOrFail(id) {}
    }

    @TLAName("TManager") @Process
    private static func transactionManager() async throws {
        if try await choosePrimaryDecision() {
            try await recordPrimaryCommit()
            try await finishAfterCommit()
        } else {
            try await recordPrimaryAbort()
            try await finishAfterAbort()
        }
    }

    @TLAName("BTManager") @Process
    private static func backupManager() async throws {
        if try await recoverHiddenDecision() {
            try await recordBackupCommit()
        } else {
            try await recordBackupAbort()
        }
    }

    /// While the manager is working or prepared, it prepares, decides or fails, and stays at `RS`.
    @TLAName("RS") @Step private mutating func prepareDecideOrFail(_ id: Manager) throws -> Bool {
        let phase = resourceManagerStates[id]
        if phase == .working || phase == .prepared {
            let move = try #oneOf(ManagerMove.allCases)
            switch move {
            case .prepare:
                try #when(phase == .working)
                resourceManagerStates[id] = .prepared
            case .commit:
                try #when(coordinatorDecision == .commit)
                resourceManagerStates[id] = .committed
            case .abort:
                try #when(phase == .working || coordinatorDecision == .abort)
                resourceManagerStates[id] = .aborted
            case .fail:
                if resourceManagersMayFail && !resourceManagers.contains(where: { manager in resourceManagerStates[manager] == .failed }) {
                    resourceManagerStates[id] = .failed
                }
            }
            return true
        } else {
            return false
        }
    }

    /// Chooses to commit (true) or abort (false), whichever the managers' states allow.
    @TLAName("TS") @Step private func choosePrimaryDecision() throws -> Bool {
        let commit = try #oneOf([false, true])
        try #when(commit ? canCommit : canAbort)
        return commit
    }

    @TLAName("TC") @Step private mutating func recordPrimaryCommit() {
        coordinatorDecision = .commit
    }

    @TLAName("F1") @Step private mutating func finishAfterCommit() {
        if transactionManagerMayFail { coordinatorDecision = .hidden }
    }

    @TLAName("TA") @Step private mutating func recordPrimaryAbort() {
        coordinatorDecision = .abort
    }

    @TLAName("F2") @Step private mutating func finishAfterAbort() {
        if transactionManagerMayFail { coordinatorDecision = .hidden }
    }

    /// Once the primary's decision is hidden, chooses to commit (true) or abort (false), whichever is allowed.
    @TLAName("BTS") @Step private func recoverHiddenDecision() throws -> Bool {
        try #when(coordinatorDecision == .hidden)
        let commit = try #oneOf([false, true])
        try #when(commit ? canCommit : canAbort)
        return commit
    }

    @TLAName("BTC") @Step private mutating func recordBackupCommit() {
        coordinatorDecision = .commit
    }

    @TLAName("BTA") @Step private mutating func recordBackupAbort() {
        coordinatorDecision = .abort
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(resourceManagerStates.keys) == resourceManagers
    }

    @TLAName("Consistency") @Invariant var consistency: Bool {
        !anyCommitted || !resourceManagerStates.values.contains(.aborted)
    }

    @TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(finished) }
}
