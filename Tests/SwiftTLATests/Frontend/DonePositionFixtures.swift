import SwiftTLA
import SwiftTLAMacros
@TLAModel
struct DoneWorker {
    private(set) var value = 0
    @Process private static func run() async throws {
        try await begin()
        try await measure()
        try await finish()
    }
    @Step private mutating func begin() { value = 1 }
    @TLAName("Measure") private mutating func measure() async throws {
        try await update()
    }
    @TLAName("done") @Step private mutating func update() { value = 2 }
    @Step private mutating func finish() { value = 3 }
}

@TLAModel
struct SoloDoneWorker {
    private(set) var value = 0

    @Process private static func run() async throws {
        try await update()
    }

    @TLAName("done") @Step private mutating func update() { value = 2 }
}
