import SwiftTLADirect

/// The README's SumSequence: one process that awaits one turn until the sequence is summed.
@DirectlyChecked
struct SumSequenceDirectModel {
    let seq: [Int]
    var sum = 0
    var n = 1

    @Process
    static func sumSequence() async throws {
        try await accumulate()
    }

    mutating func accumulate() -> Progress<Void> {
        if n <= seq.count {
            sum += seq[n - 1]
            n += 1
            return .pending
        } else {
            return .completed()
        }
    }

    @Invariant var sumIsPrefix: Bool { sum == seq.prefix(n - 1).reduce(0, +) }
}

/// Dijkstra's mutual exclusion algorithm with the turn bodies and the process function of the upstream port
/// (`dijkstra-mutex/DijkstraMutex.swift`). `exclusive` false leaves out the final check, which is the defect that
/// lets two processes into the critical section.
@DirectlyChecked
struct DijkstraMutexDirectModel {
    enum Process: CaseIterable, Sendable { case one, two, three, four }
    enum Temporary: Hashable, Sendable { case notAssigned, owner(Process), peers(Set<Process>) }

    let processes: [Process]
    let exclusive: Bool
    var outsideProtocol: [Process: Bool]
    var outsideFinalCheck: [Process: Bool]
    var preferredProcess: Process
    var temporary: [Process: Temporary]

    init(processes: [Process], preferred: Process, exclusive: Bool = true) {
        self.processes = processes
        self.exclusive = exclusive
        outsideProtocol = Dictionary(uniqueKeysWithValues: processes.map { ($0, true) })
        outsideFinalCheck = Dictionary(uniqueKeysWithValues: processes.map { ($0, true) })
        preferredProcess = preferred
        temporary = Dictionary(uniqueKeysWithValues: processes.map { ($0, Temporary.notAssigned) })
    }

    @Process(each: \Self.processes)
    static func compete(process: Process) async throws {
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

    mutating func announceIntent(_ process: Process) { outsideProtocol[process] = false }

    func checkTurn(_ process: Process) -> Bool { preferredProcess != process }

    mutating func withdrawClaim(_ process: Process) { outsideFinalCheck[process] = true }

    mutating func readOwner(_ process: Process) { temporary[process] = .owner(preferredProcess) }

    func checkOwnerIntent(_ process: Process) -> Bool {
        guard case .owner(let owner) = temporary[process] else { preconditionFailure("The process has read no owner.") }
        return outsideProtocol[owner] == true
    }

    mutating func takeTurn(_ process: Process) { preferredProcess = process }

    func retryTurn(_ process: Process) {}

    mutating func beginPeerCheck(_ process: Process) {
        outsideFinalCheck[process] = false
        temporary[process] = .peers(Set(processes).subtracting([process]))
    }

    mutating func checkNextPeer(_ process: Process) throws -> Progress<Bool> {
        guard case .peers(let remaining) = temporary[process] else { preconditionFailure("The process checks no peers.") }
        if remaining.isEmpty || !exclusive {
            return .completed(true)
        } else {
            let peer = try oneOf(processes.filter(remaining.contains))
            temporary[process] = .peers(remaining.subtracting([peer]))
            if outsideFinalCheck[peer] == true {
                return .pending
            } else {
                return .completed(false)
            }
        }
    }

    func critical(_ process: Process) {}

    mutating func releaseClaim(_ process: Process) { outsideFinalCheck[process] = true }

    mutating func withdrawIntent(_ process: Process) { outsideProtocol[process] = true }

    func nonCritical(_ process: Process) {}

    @Invariant var mutualExclusion: Bool {
        processes.indices.filter { control.awaitedTurn(ofProcessAt: $0) == 9 }.count <= 1
    }
}

/// One procedure called from two places of a process, each time with an argument read from the state.
@DirectlyChecked
struct RepeatedCallDirectModel {
    var total = 0
    var amount = 1

    @Process
    static func main() async throws {
        try await addTwice(\.amount)
        try await raise()
        try await addTwice(\.amount)
        try await finish()
    }

    @Procedure
    static func addTwice(_ amount: Int) async throws {
        try await add(amount)
        try await add(amount)
    }

    mutating func add(_ amount: Int) { total += amount }

    mutating func raise() throws { amount = try oneOf([1, 5]) }

    func finish() {}

    var finished: Bool { control.positions == [.finished] }

    @Invariant var totalAfterBothCalls: Bool { !finished || total == 2 + 2 * amount }
}
