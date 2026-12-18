import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PendingScan {
    private(set) var count = 0
    private(set) var total = 0
    @Control private(set) var saved = 0

    @Process
    private static func countTwice() async throws {
        let result = try await scan()
        try await record(result)
    }

    @TLAName("Scan")
    @Step private mutating func scan() -> Progress<Int> {
        if count < 2 {
            count += 1
            saved += count
            return .pending
        } else {
            return .completed(saved)
        }
    }

    @TLAName("Record")
    @Step private mutating func record(_ value: Int) {
        total = value
    }

    @TLAName("FinalTotal") @Invariant var finalTotal: Bool { position != .finished || total == 3 }
}

@TLAModel
struct InterleavedTurns {
    private(set) var count = 0
    private(set) var total = 0
    @Control private(set) var saved: [Int: Int] = Dictionary(uniqueKeysWithValues: (1...2).map { ($0, 0) })

    var participants: ClosedRange<Int> { 1...2 }

    @Process
    private static func collect(@In(\Self.participants) id: Int) async throws {
        let contribution = try await reserve(id)
        try await record(id, value: contribution)
    }

    @Step private mutating func reserve(_ id: Int) -> Progress<Int> {
        count += 1
        saved[id] = count
        return .completed(saved[id]!)
    }

    @Step private mutating func record(_ id: Int, value: Int) {
        total += value
    }
}
