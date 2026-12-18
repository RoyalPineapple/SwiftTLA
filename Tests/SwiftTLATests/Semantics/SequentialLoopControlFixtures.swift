import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GuardedEndlessLoop {
    private(set) var value = 0

    @Process("loop", label: "Loop")
    private static func run() async throws {
        while true { try await advance() }
    }

    private mutating func advance() throws {
        try require(value < 1)
        value += 1
    }
}

@TLAModel
struct FinishingLoop {
    private(set) var value = 0

    @Process("loop", label: "Loop")
    private static func run() async throws {
        while try await advance() {}
    }

    private mutating func advance() -> Bool {
        if value < 1 {
            value += 1
            return true
        } else {
            return false
        }
    }
}
