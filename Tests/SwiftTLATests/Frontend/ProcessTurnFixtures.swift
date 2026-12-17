import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PendingScan {
    var count = 0
    var total = 0
    @Control var saved = 0

    @Process
    static func countTwice() async throws {
        let result = try await scan()
        try await record(result)
    }

    @TLAName("Scan")
    mutating func scan() -> Progress<Int> {
        if count < 2 {
            count += 1
            saved += count
            return .pending
        } else {
            return .completed(saved)
        }
    }

    @TLAName("Record")
    mutating func record(_ value: Int) {
        total = value
    }

    @Invariant("FinalTotal") var finalTotal: Bool { !isFinished || total == 3 }
}

@TLAModel
struct FailingTurn {
    var prepared = false
    var started = false
    var amount = 9_223_372_036_854_775_807

    @Process
    static func transfer() async throws {
        try await prepare()
        try await increment()
    }

    mutating func prepare() { prepared = true }

    mutating func increment() {
        started = true
        amount += 1
    }
}

@TLAModel
struct InterleavedTurns {
    var count = 0
    var total = 0
    @Control var saved: [Int: Int] = Dictionary(uniqueKeysWithValues: (1...2).map { ($0, 0) })

    var participants: ClosedRange<Int> { 1...2 }

    @Process
    static func collect(@In(\Self.participants) id: Int) async throws {
        let contribution = try await reserve(id)
        try await record(id, value: contribution)
    }

    mutating func reserve(_ id: Int) -> Progress<Int> {
        count += 1
        saved[id] = count
        return .completed(saved[id]!)
    }

    mutating func record(_ id: Int, value: Int) {
        total += value
    }
}
