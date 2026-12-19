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

    package enum Location: String, CaseIterable {
        case rs = "RS", ts = "TS", tc = "TC", f1 = "F1", ta = "TA", f2 = "F2"
        case bts = "BTS", btc = "BTC", bta = "BTA", done = "Done"
    }

    enum ManagerMove: CaseIterable { case prepare, commit, abort, fail }
    package typealias Process = OneOf<Manager, Int>

    @TLAName("RM") package let resourceManagers: Set<Manager>
    @TLAName("RMMAYFAIL") package let resourceManagersMayFail: Bool
    @TLAName("TMMAYFAIL") package let transactionManagerMayFail: Bool

    @TLAName("rmState") private(set) package var resourceManagerStates: [Manager: Phase]
    @TLAName("tmState") private(set) package var coordinatorDecision: Decision = .undecided
    @TLAName("pc") private(set) package var locations: [Process: Location]

    var anyCommitted: Bool { resourceManagers.contains { manager in resourceManagerStates[manager]! == .committed } }
    var canCommit: Bool { resourceManagers.allSatisfy { manager in resourceManagerStates[manager]! == .prepared } || anyCommitted }
    var canAbort: Bool {
        resourceManagers.contains { manager in
            resourceManagerStates[manager]! == .aborted || resourceManagerStates[manager]! == .failed
        } && !anyCommitted
    }
    var finished: Bool { locations.values.allSatisfy { location in location == .done } }

    init(resourceManagers: Set<Manager>, resourceManagersMayFail: Bool, transactionManagerMayFail: Bool) {
        self.resourceManagers = resourceManagers
        self.resourceManagersMayFail = resourceManagersMayFail
        self.transactionManagerMayFail = transactionManagerMayFail
        resourceManagerStates = Dictionary(uniqueKeysWithValues: resourceManagers.map { manager in (manager, Phase.working) })
        locations = Dictionary(uniqueKeysWithValues: Self.processes(resourceManagers).map { process in
            (process, Self.startLocation(process))
        })
    }

    static func processes(_ managers: Set<Manager>) -> Set<Process> {
        let resources = Set(managers.map { manager in Process.first(manager) })
        return resources.union(Set([Process.second(0), Process.second(10)]))
    }

    static func startLocation(_ process: Process) -> Location {
        process == Process.second(0) ? Location.ts : (process == Process.second(10) ? Location.bts : Location.rs)
    }

    @Fair(.each) @TLAName("RS") @Action
    mutating func prepareDecideOrFail(@In(\Self.resourceManagers) process: Manager) throws {
        let key: Process = Process.first(process)
        try #when(locations[key]! == .rs)
        let phase = resourceManagerStates[process]!
        if phase == .working || phase == .prepared {
            let move = try #oneOf(ManagerMove.allCases)
            switch move {
            case .prepare:
                try #when(phase == .working)
                resourceManagerStates[process] = .prepared
            case .commit:
                try #when(coordinatorDecision == .commit)
                resourceManagerStates[process] = .committed
            case .abort:
                try #when(phase == .working || coordinatorDecision == .abort)
                resourceManagerStates[process] = .aborted
            case .fail:
                if resourceManagersMayFail && !resourceManagers.contains(where: { manager in resourceManagerStates[manager]! == .failed }) {
                    resourceManagerStates[process] = .failed
                }
            }
        } else {
            locations[key] = .done
        }
    }

    @TLAName("TS") @Action mutating func choosePrimaryDecision() throws {
        try #when(locations[Process.second(0)]! == .ts)
        let commit = try #oneOf([false, true])
        try #when(commit ? canCommit : canAbort)
        locations[Process.second(0)] = commit ? Location.tc : Location.ta
    }

    @TLAName("TC") @Action mutating func recordPrimaryCommit() throws {
        try #when(locations[Process.second(0)]! == .tc)
        coordinatorDecision = .commit
        locations[Process.second(0)] = .f1
    }

    @TLAName("F1") @Action mutating func finishAfterCommit() throws {
        try #when(locations[Process.second(0)]! == .f1)
        if transactionManagerMayFail { coordinatorDecision = .hidden }
        locations[Process.second(0)] = .done
    }

    @TLAName("TA") @Action mutating func recordPrimaryAbort() throws {
        try #when(locations[Process.second(0)]! == .ta)
        coordinatorDecision = .abort
        locations[Process.second(0)] = .f2
    }

    @TLAName("F2") @Action mutating func finishAfterAbort() throws {
        try #when(locations[Process.second(0)]! == .f2)
        if transactionManagerMayFail { coordinatorDecision = .hidden }
        locations[Process.second(0)] = .done
    }

    @TLAName("BTS") @Action mutating func recoverHiddenDecision() throws {
        try #when(locations[Process.second(10)]! == .bts && coordinatorDecision == .hidden)
        let commit = try #oneOf([false, true])
        try #when(commit ? canCommit : canAbort)
        locations[Process.second(10)] = commit ? Location.btc : Location.bta
    }

    @TLAName("BTC") @Action mutating func recordBackupCommit() throws {
        try #when(locations[Process.second(10)]! == .btc)
        coordinatorDecision = .commit
        locations[Process.second(10)] = .done
    }

    @TLAName("BTA") @Action mutating func recordBackupAbort() throws {
        try #when(locations[Process.second(10)]! == .bta)
        coordinatorDecision = .abort
        locations[Process.second(10)] = .done
    }

    @TLAName("Terminating") @Action mutating func terminating() throws { try #when(finished) }

    @Fairness var primaryProgress: FairnessRule<Action> {
        .weak(anyOf: [.choosePrimaryDecision, .recordPrimaryCommit, .finishAfterCommit, .recordPrimaryAbort, .finishAfterAbort])
    }
    @Fairness var backupProgress: FairnessRule<Action> {
        .weak(anyOf: [.recoverHiddenDecision, .recordBackupCommit, .recordBackupAbort])
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(resourceManagerStates.keys) == resourceManagers
            && resourceManagers.allSatisfy { manager in Phase.allCases.contains(resourceManagerStates[manager]!) }
            && Decision.allCases.contains(coordinatorDecision)
    }

    @TLAName("Consistency") @Invariant var consistency: Bool {
        !anyCommitted || !resourceManagers.contains { manager in resourceManagerStates[manager]! == .aborted }
    }

    @TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(finished) }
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
