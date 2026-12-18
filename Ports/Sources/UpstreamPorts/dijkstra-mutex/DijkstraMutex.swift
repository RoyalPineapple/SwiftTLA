// Processes coordinate entry to a critical section using Dijkstra’s mutual exclusion algorithm.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/dijkstra-mutex/DijkstraMutex.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("DijkstraMutex") @TLAModel
package struct DijkstraMutexModel {
    package enum Process: CaseIterable {
        @TLAName("p1") case one
        @TLAName("p2") case two
        @TLAName("p3") case three
        @TLAName("p4") case four
    }

    /// The published value before a process writes `temp`, distinct from each peer and peer set.
    package enum TemporaryInitial: CaseIterable {
        @TLAName("defaultInitValue") case notAssigned
    }

    package typealias ActiveTemporary = OneOf<Process, Set<Process>>
    package typealias Temporary = OneOf<TemporaryInitial, ActiveTemporary>

    @TLAName("Proc") package let processes: Set<Process>

    @TLAName("b") private(set) package var outsideProtocol: [Process: Bool]
    @TLAName("c") private(set) package var outsideFinalCheck: [Process: Bool]
    @TLAName("k") private(set) package var preferredProcess: Process
    @TLAName("temp") private(set) package var temporary: [Process: Temporary]

    init(processes: Set<Process>) {
        self.processes = processes
        outsideProtocol = Dictionary(uniqueKeysWithValues: processes.map { process in (process, true) })
        outsideFinalCheck = Dictionary(uniqueKeysWithValues: processes.map { process in (process, true) })
        preferredProcess = #anyOf(processes)
        temporary = Dictionary(uniqueKeysWithValues: processes.map { process in
            (process, OneOf<TemporaryInitial, ActiveTemporary>.first(TemporaryInitial.notAssigned))
        })
    }

    @Fair @TLAName("DijkstraMutex") @Process
    private static func compete(@In(\Self.processes) process: Process) async throws {
        while true {
            try await announceIntent(process)
            while true {
                while try await checkTurn(process) {
                    try await withdrawClaim(process)
                    try await readOwner(process)
                    if try await checkOwnerIntent(process) {
                        try await takeTurn(process)
                    }
                    try await retryTurn(process)
                }
                try await beginPeerCheck(process)
                if try await checkNextPeer(process) { break }
            }
            try await critical(process)
            try await releaseClaim(process)
            try await withdrawIntent(process)
            try await nonCritical(process)
        }
    }

    @TLAName("Li0")
    @Step private mutating func announceIntent(_ process: Process) {
        outsideProtocol[process] = false
    }

    @TLAName("Li1")
    @Step private func checkTurn(_ process: Process) -> Bool {
        preferredProcess != process
    }

    @TLAName("Li2")
    @Step private mutating func withdrawClaim(_ process: Process) {
        outsideFinalCheck[process] = true
    }

    @TLAName("Li3a")
    @Step private mutating func readOwner(_ process: Process) {
        let owner: ActiveTemporary = OneOf<Process, Set<Process>>.first(preferredProcess)
        temporary[process] = OneOf<TemporaryInitial, ActiveTemporary>.second(owner)
    }

    @TLAName("Li3b")
    @Step private func checkOwnerIntent(_ process: Process) -> Bool {
        let owner = temporary[process]!.secondValue!.firstValue!
        return outsideProtocol[owner]!
    }

    @TLAName("Li3c")
    @Step private mutating func takeTurn(_ process: Process) {
        preferredProcess = process
    }

    @TLAName("Li3d")
    @Step private func retryTurn(_ process: Process) {}

    @TLAName("Li4a")
    @Step private mutating func beginPeerCheck(_ process: Process) {
        outsideFinalCheck[process] = false
        let peers = processes.subtracting(Set([process]))
        let pending: ActiveTemporary = OneOf<Process, Set<Process>>.second(peers)
        temporary[process] = OneOf<TemporaryInitial, ActiveTemporary>.second(pending)
    }

    @TLAName("Li4b")
    @Step private mutating func checkNextPeer(_ process: Process) throws -> Progress<Bool> {
        let remaining = temporary[process]!.secondValue!.secondValue!
        if remaining.isEmpty {
            return .completed(true)
        } else {
            let peer = try #oneOf(remaining)
            let peers = remaining.subtracting(Set([peer]))
            let pending: ActiveTemporary = OneOf<Process, Set<Process>>.second(peers)
            temporary[process] = OneOf<TemporaryInitial, ActiveTemporary>.second(pending)
            if outsideFinalCheck[peer]! {
                return .pending
            } else {
                return .completed(false)
            }
        }
    }

    @TLAName("cs")
    @Step private func critical(_ process: Process) {}

    @TLAName("Li5")
    @Step private mutating func releaseClaim(_ process: Process) {
        outsideFinalCheck[process] = true
    }

    @TLAName("Li6")
    @Step private mutating func withdrawIntent(_ process: Process) {
        outsideProtocol[process] = true
    }

    @TLAName("ncs")
    @Step private func nonCritical(_ process: Process) {}

    @Fairness var NonCriticalMayStutter: FairnessRule<Action> { .excluding([.nonCritical]) }

    @TLAName("MutualExclusion") @Invariant var mutualExclusion: Bool {
        processes.allSatisfy { first in
            processes.allSatisfy { second in
                first == second || !(position[first] == .critical && position[second] == .critical)
            }
        }
    }

    var anyoneCritical: Bool { processes.contains { process in position[process] == .critical } }

    @TLAName("DeadlockFree") @Temporal func deadlockFree(@In(\Self.processes) process: Process) -> TemporalProperty {
        .leadsTo(position[process] == .announceIntent, anyoneCritical)
    }

    @TLAName("StarvationFree") @Temporal func starvationFree(@In(\Self.processes) process: Process) -> TemporalProperty {
        .leadsTo(position[process] == .announceIntent, position[process] == .critical)
    }

    @TLAName("DeadlockFreedom") @Temporal func deadlockFreedom(@In(\Self.processes) process: Process) -> TemporalProperty {
        .leadsTo(position[process] != .releaseClaim && position[process] != .withdrawIntent
            && position[process] != .nonCritical, anyoneCritical)
    }
}
