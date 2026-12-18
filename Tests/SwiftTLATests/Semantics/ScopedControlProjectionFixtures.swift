import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScopedControlProjectionMachine {
    @Process("algorithm")
    private static func run() async throws {
        try await start()
        try await outer()
        try await finish()
    }

    private func start() {}

    private mutating func outer() async {
        await outerEnter()
        await inner()
        await resume()
    }

    @TLAName("enter")
    private func outerEnter() {}

    private func resume() {}

    private mutating func inner() async {
        await innerEnter()
    }

    @TLAName("enter")
    private func innerEnter() {}

    private func finish() {}
}
