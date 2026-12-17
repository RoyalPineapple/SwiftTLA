import SwiftTLADirect

/// What an unfinished or a finished turn returns, as model authors write it.
enum Progress<Value: Sendable>: Sendable {
    case pending
    case completed(Value)
}

extension Progress where Value == Void {
    static func completed() -> Self { .completed(()) }
}

/// The README's SumSequence: one process that awaits one turn until the sequence is summed.
struct SumSequenceDirectModel: DirectProcessModel {
    let seq: [Int]
    var sum = 0
    var n = 1
    var control = ProcessControl()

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

    // What the model macro will write: one async method for each turn, the names and the dispatch.
    static func accumulate(line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 0, line: line, column: column)
    }

    static let turns = [DirectTurn("a")]
    static let actions = [DirectAction("process", parameterCount: 1)]
    static let invariants = [DirectInvariant<Self>("SumIsPrefix") { $0.sum == $0.seq.prefix($0.n - 1).reduce(0, +) }]
    var processIDs: [Int] { [0] }

    static func run(_ process: Int) async throws { try await sumSequence() }

    mutating func turn(_ index: Int, of process: Int) throws -> TurnOutcome {
        switch accumulate() {
        case .pending: .pending
        case .completed: .completed(.none)
        }
    }

    mutating func step(_ index: Int) throws -> String { try processStep() }
}

/// Dijkstra's mutual exclusion algorithm with the turn bodies and the process function of the upstream port
/// (`dijkstra-mutex/DijkstraMutex.swift`). `exclusive` false leaves out the final check, which is the defect that
/// lets two processes into the critical section.
struct DijkstraMutexDirectModel: DirectProcessModel {
    enum Process: CaseIterable, Sendable { case one, two, three, four }
    enum Temporary: Hashable, Sendable { case notAssigned, owner(Process), peers(Set<Process>) }

    let processes: [Process]
    let exclusive: Bool
    var outsideProtocol: [Process: Bool]
    var outsideFinalCheck: [Process: Bool]
    var preferredProcess: Process
    var temporary: [Process: Temporary]
    var control = ProcessControl()

    init(processes: [Process], preferred: Process, exclusive: Bool = true) {
        self.processes = processes
        self.exclusive = exclusive
        outsideProtocol = Dictionary(uniqueKeysWithValues: processes.map { ($0, true) })
        outsideFinalCheck = Dictionary(uniqueKeysWithValues: processes.map { ($0, true) })
        preferredProcess = preferred
        temporary = Dictionary(uniqueKeysWithValues: processes.map { ($0, Temporary.notAssigned) })
    }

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

    var mutualExclusion: Bool {
        processes.indices.filter { control.awaitedTurn(ofProcessAt: $0) == 9 }.count <= 1
    }

    // What the model macro will write: one async method for each turn, the names and the dispatch.
    static func announceIntent(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 0, line: line, column: column)
    }

    static func checkTurn(_ process: Process, line: Int = #line, column: Int = #column) async throws -> Bool {
        try await ProcessRun.result(ofTurn: 1, line: line, column: column)
    }

    static func withdrawClaim(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 2, line: line, column: column)
    }

    static func readOwner(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 3, line: line, column: column)
    }

    static func checkOwnerIntent(_ process: Process, line: Int = #line, column: Int = #column) async throws -> Bool {
        try await ProcessRun.result(ofTurn: 4, line: line, column: column)
    }

    static func takeTurn(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 5, line: line, column: column)
    }

    static func retryTurn(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 6, line: line, column: column)
    }

    static func beginPeerCheck(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 7, line: line, column: column)
    }

    static func checkNextPeer(_ process: Process, line: Int = #line, column: Int = #column) async throws -> Bool {
        try await ProcessRun.result(ofTurn: 8, line: line, column: column)
    }

    static func critical(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 9, line: line, column: column)
    }

    static func releaseClaim(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 10, line: line, column: column)
    }

    static func withdrawIntent(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 11, line: line, column: column)
    }

    static func nonCritical(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 12, line: line, column: column)
    }

    static let turns = [
        DirectTurn("Li0"), .deciding("Li1"), DirectTurn("Li2"), DirectTurn("Li3a"), .deciding("Li3b"), DirectTurn("Li3c"),
        DirectTurn("Li3d"), DirectTurn("Li4a"), .deciding("Li4b"), DirectTurn("cs"), DirectTurn("Li5"), DirectTurn("Li6"),
        DirectTurn("ncs")
    ]
    static let actions = [DirectAction("process", parameterCount: 1)]
    static let invariants = [DirectInvariant<Self>("MutualExclusion") { $0.mutualExclusion }]
    var processIDs: [Process] { processes }

    static func run(_ process: Process) async throws { try await compete(process: process) }

    mutating func turn(_ index: Int, of process: Process) throws -> TurnOutcome {
        switch index {
        case 0: announceIntent(process)
        case 1: return .completed(TurnResult(checkTurn(process)))
        case 2: withdrawClaim(process)
        case 3: readOwner(process)
        case 4: return .completed(TurnResult(checkOwnerIntent(process)))
        case 5: takeTurn(process)
        case 6: retryTurn(process)
        case 7: beginPeerCheck(process)
        case 8:
            switch try checkNextPeer(process) {
            case .pending: return .pending
            case .completed(let entered): return .completed(TurnResult(entered))
            }
        case 9: critical(process)
        case 10: releaseClaim(process)
        case 11: withdrawIntent(process)
        default: nonCritical(process)
        }
        return .completed(.none)
    }

    mutating func step(_ index: Int) throws -> String { try processStep() }
}

/// A process function that counts its turns in a local variable, which the await alone does not show.
struct LocalCounterDirectModel: DirectProcessModel {
    var ticks = 0
    var control = ProcessControl()

    static func twice() async throws {
        var count = 0
        while count < 2 {
            try await tick()
            count += 1
        }
    }

    mutating func tick() { ticks += 1 }

    static func tick(line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 0, line: line, column: column)
    }

    static let turns = [DirectTurn("tick")]
    static let actions = [DirectAction("process", parameterCount: 1)]
    static let invariants: [DirectInvariant<Self>] = []
    var processIDs: [Int] { [0] }

    static func run(_ process: Int) async throws { try await twice() }

    mutating func turn(_ index: Int, of process: Int) throws -> TurnOutcome {
        tick()
        return .completed(.none)
    }

    mutating func step(_ index: Int) throws -> String { try processStep() }
}
