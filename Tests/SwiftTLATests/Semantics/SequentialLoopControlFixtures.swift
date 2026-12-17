import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GuardedEndlessLoop {
    var value = 0

    @Process("loop", label: "Loop")
    static func run() async throws {
        while true { try await advance() }
    }

    mutating func advance() throws {
        try require(value < 1)
        value += 1
    }
}

@TLAModel
struct FinishingLoop {
    var value = 0

    @Process("loop", label: "Loop")
    static func run() async throws {
        while try await advance() {}
    }

    mutating func advance() -> Bool {
        if value < 1 {
            value += 1
            return true
        } else {
            return false
        }
    }
}
