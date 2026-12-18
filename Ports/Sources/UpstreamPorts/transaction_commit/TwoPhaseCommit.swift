// A transaction manager collects prepared messages and tells the participants to commit or
// abort.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/transaction_commit/TwoPhase.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TwoPhaseCommitModel {
    package enum Manager: CaseIterable {
        case r1, r2, r3
    }

    package enum Phase: String, CaseIterable {
        case working, prepared, committed, aborted
    }

    package enum Coordinator: String, CaseIterable, Sendable {
        case undecided = "init"
        case committed, aborted
    }

    /// A message, tagged with its upstream `type`: `[type |-> "Prepared", rm |-> r1]`, `[type |-> "Commit"]`.
    @TLATag("type")
    package enum Message: Hashable {
        @TLAName("Prepared") case prepared(rm: Manager)
        @TLAName("Commit") case commit
        @TLAName("Abort") case abort
    }

    @TLAName("RM") package let resourceManagers: Set<Manager>

    @TLAName("rmState") private(set) package var resourceManagerStates: [Manager: Phase]
    @TLAName("tmState") private(set) package var coordinatorState: Coordinator = .undecided
    @TLAName("tmPrepared") private(set) package var preparedManagers: Set<Manager> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(resourceManagers: Set<Manager>) {
        self.resourceManagers = resourceManagers
        resourceManagerStates = Dictionary(uniqueKeysWithValues: resourceManagers.map { manager in (manager, Phase.working) })
    }

    @TLAName("TMRcvPrepared") @Action mutating func recordPreparedManager(manager: Manager) throws {
        try require(resourceManagers.contains(manager))
        try require(coordinatorState == .undecided)
        try require(messages.contains(.prepared(rm: manager)))
        preparedManagers.insert(manager)
    }

    @TLAName("TMCommit") @Action mutating func broadcastCommit() throws {
        try require(coordinatorState == .undecided && preparedManagers == resourceManagers)
        coordinatorState = .committed
        messages.insert(.commit)
    }

    @TLAName("TMAbort") @Action mutating func broadcastAbort() throws {
        try require(coordinatorState == .undecided)
        coordinatorState = .aborted
        messages.insert(.abort)
    }

    @TLAName("RMPrepare") @Action mutating func prepareAndNotifyCoordinator(manager: Manager) throws {
        try require(resourceManagers.contains(manager))
        try require(resourceManagerStates[manager] == .working)
        resourceManagerStates[manager] = .prepared
        messages.insert(.prepared(rm: manager))
    }

    @TLAName("RMChooseToAbort") @Action mutating func abortLocally(manager: Manager) throws {
        try require(resourceManagers.contains(manager))
        try require(resourceManagerStates[manager] == .working)
        resourceManagerStates[manager] = .aborted
    }

    @TLAName("RMRcvCommitMsg") @Action mutating func applyCommitMessage(manager: Manager) throws {
        try require(resourceManagers.contains(manager))
        try require(messages.contains(.commit))
        resourceManagerStates[manager] = .committed
    }

    @TLAName("RMRcvAbortMsg") @Action mutating func applyAbortMessage(manager: Manager) throws {
        try require(resourceManagers.contains(manager))
        try require(messages.contains(.abort))
        resourceManagerStates[manager] = .aborted
    }

    @TLAName("TPTypeOK") @Invariant var wellTyped: Bool {
        Set(resourceManagerStates.keys) == resourceManagers
            && preparedManagers.isSubset(of: resourceManagers)
            && messages.allSatisfy { message in
                switch message {
                case .prepared(let manager): resourceManagers.contains(manager)
                case .commit, .abort: true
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
