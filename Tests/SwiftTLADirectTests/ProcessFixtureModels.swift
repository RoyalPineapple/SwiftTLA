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

    static let turns = ["a"]
    static let actions = [DirectAction("process", parameterCount: 1)]
    static let invariants = [DirectInvariant<Self>("SumIsPrefix") { $0.sum == $0.seq.prefix($0.n - 1).reduce(0, +) }]
    var processIDs: [Int] { [0] }

    static func run(_ process: Int) async throws { try await sumSequence() }

    mutating func turn(_ index: Int, with arguments: ProcessValue) throws -> TurnOutcome {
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
        try await ProcessRun.completion(ofTurn: 0, arguments: ProcessValue(process), line: line, column: column)
    }

    static func checkTurn(_ process: Process, line: Int = #line, column: Int = #column) async throws -> Bool {
        try await ProcessRun.result(ofTurn: 1, arguments: ProcessValue(process), line: line, column: column)
    }

    static func withdrawClaim(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 2, arguments: ProcessValue(process), line: line, column: column)
    }

    static func readOwner(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 3, arguments: ProcessValue(process), line: line, column: column)
    }

    static func checkOwnerIntent(_ process: Process, line: Int = #line, column: Int = #column) async throws -> Bool {
        try await ProcessRun.result(ofTurn: 4, arguments: ProcessValue(process), line: line, column: column)
    }

    static func takeTurn(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 5, arguments: ProcessValue(process), line: line, column: column)
    }

    static func retryTurn(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 6, arguments: ProcessValue(process), line: line, column: column)
    }

    static func beginPeerCheck(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 7, arguments: ProcessValue(process), line: line, column: column)
    }

    static func checkNextPeer(_ process: Process, line: Int = #line, column: Int = #column) async throws -> Bool {
        try await ProcessRun.result(ofTurn: 8, arguments: ProcessValue(process), line: line, column: column)
    }

    static func critical(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 9, arguments: ProcessValue(process), line: line, column: column)
    }

    static func releaseClaim(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 10, arguments: ProcessValue(process), line: line, column: column)
    }

    static func withdrawIntent(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 11, arguments: ProcessValue(process), line: line, column: column)
    }

    static func nonCritical(_ process: Process, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 12, arguments: ProcessValue(process), line: line, column: column)
    }

    static let turns = ["Li0", "Li1", "Li2", "Li3a", "Li3b", "Li3c", "Li3d", "Li4a", "Li4b", "cs", "Li5", "Li6", "ncs"]
    static let actions = [DirectAction("process", parameterCount: 1)]
    static let invariants = [DirectInvariant<Self>("MutualExclusion") { $0.mutualExclusion }]
    var processIDs: [Process] { processes }

    static func run(_ process: Process) async throws { try await compete(process: process) }

    mutating func turn(_ index: Int, with arguments: ProcessValue) throws -> TurnOutcome {
        let process: Process = arguments.unwrapped()
        switch index {
        case 0: announceIntent(process)
        case 1: return .completed(ProcessValue(checkTurn(process)))
        case 2: withdrawClaim(process)
        case 3: readOwner(process)
        case 4: return .completed(ProcessValue(checkOwnerIntent(process)))
        case 5: takeTurn(process)
        case 6: retryTurn(process)
        case 7: beginPeerCheck(process)
        case 8:
            switch try checkNextPeer(process) {
            case .pending: return .pending
            case .completed(let entered): return .completed(ProcessValue(entered))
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

/// One procedure called from two places of a process, each time with an argument read from the state.
struct RepeatedCallDirectModel: DirectProcessModel {
    var total = 0
    var amount = 1
    var control = ProcessControl()

    static func main() async throws {
        try await addTwice(\.amount)
        try await raise()
        try await addTwice(\.amount)
        try await finish()
    }

    // A procedure. The model macro will mark it so that a call takes the method below it, which notes the call.
    @_disfavoredOverload
    static func addTwice(_ amount: Int) async throws {
        try await add(amount)
        try await add(amount)
    }

    mutating func add(_ amount: Int) { total += amount }

    mutating func raise() throws { amount = try oneOf([1, 5]) }

    func finish() {}

    var finished: Bool { control.positions == [.finished] }

    // What the model macro will write.
    static func addTwice(_ amount: Int, line: Int = #line, column: Int = #column) async throws {
        let body: (Int) async throws -> Void = Self.addTwice(_:)
        try await ProcessRun.call("addTwice", arguments: ProcessValue(amount), line: line, column: column) {
            try await body(amount)
        }
    }

    static func addTwice(_ amount: any KeyPath<Self, Int> & Sendable, line: Int = #line, column: Int = #column) async throws {
        try await addTwice(ProcessRun.read(amount), line: line, column: column)
    }

    static func add(_ amount: Int, line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 0, arguments: ProcessValue(amount), line: line, column: column)
    }

    static func raise(line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 1, line: line, column: column)
    }

    static func finish(line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(ofTurn: 2, line: line, column: column)
    }

    static let turns = ["add", "raise", "finish"]
    static let actions = [DirectAction("process", parameterCount: 1)]
    static let invariants = [
        DirectInvariant<Self>("TotalAfterBothCalls") { !$0.finished || $0.total == 2 + 2 * $0.amount }
    ]
    var processIDs: [Int] { [0] }

    static func run(_ process: Int) async throws { try await main() }

    mutating func turn(_ index: Int, with arguments: ProcessValue) throws -> TurnOutcome {
        switch index {
        case 0: add(arguments.unwrapped())
        case 1: try raise()
        default: finish()
        }
        return .completed(.none)
    }

    mutating func step(_ index: Int) throws -> String { try processStep() }
}
