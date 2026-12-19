import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScopedControlProjectionMachine {
    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await start()
        try await outer()
        try await finish()
    }

    @Step private func start() {}

    private mutating func outer() async {
        await outerEnter()
        await inner()
        await resume()
    }

    @TLAName("enter")
    @Step private func outerEnter() {}

    @Step private func resume() {}

    private mutating func inner() async {
        await innerEnter()
    }

    @TLAName("enter")
    @Step private func innerEnter() {}

    @Step private func finish() {}
}
