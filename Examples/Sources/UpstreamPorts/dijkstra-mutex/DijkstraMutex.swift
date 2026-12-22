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

    /// A process's `temp`: the published default before the first write, the owner it read, or the peers it still
    /// has to check.
    package enum Temporary: Hashable {
        @TLAName("defaultInitValue") case notAssigned
        case owner(process: Process)
        case peersToCheck(peers: Set<Process>)
    }

    @TLAName("Proc") package let processes: Set<Process>

    @TLAName("b") private(set) package var outsideProtocol: TotalMap<Process, Bool>
    @TLAName("c") private(set) package var outsideFinalCheck: TotalMap<Process, Bool>
    @TLAName("k") private(set) package var preferredProcess: Process
    @TLAName("temp") private(set) package var temporary: TotalMap<Process, Temporary>

    init(processes: Set<Process>) {
        self.processes = processes
        outsideProtocol = TotalMap(keys: processes, repeating: true)
        outsideFinalCheck = TotalMap(keys: processes, repeating: true)
        preferredProcess = #anyOf(processes)
        temporary = TotalMap(keys: processes, repeating: Temporary.notAssigned)
    }

    /// The peers a process still has to check. Li4a stores them in `temp` before the first Li4b reads them.
    static func peersToCheck(_ temporary: Temporary) -> Set<Process> {
        switch temporary {
        case .peersToCheck(let peers): peers
        default: Set<Process>()
        }
    }

    @TLAName("DijkstraMutex") @Process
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
        temporary[process] = Temporary.owner(process: preferredProcess)
    }

    @TLAName("Li3b")
    @Step private func checkOwnerIntent(_ process: Process) -> Bool {
        // Li3a has just stored the owner in `temp`.
        switch temporary[process] {
        case .owner(let owner): outsideProtocol[owner]
        default: false
        }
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
        temporary[process] = Temporary.peersToCheck(peers: processes.subtracting([process]))
    }

    @TLAName("Li4b")
    @Step private mutating func checkNextPeer(_ process: Process) throws -> Progress<Bool> {
        let remaining = Self.peersToCheck(temporary[process])
        if remaining.isEmpty {
            return .completed(true)
        } else {
            let peer = try #oneOf(remaining)
            temporary[process] = Temporary.peersToCheck(peers: remaining.subtracting([peer]))
            if outsideFinalCheck[peer] {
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

    @TLAName("NonCriticalMayStutter") @Fairness
    var nonCriticalMayStutter: FairnessRule<Action> { .excluding([.nonCritical]) }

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
