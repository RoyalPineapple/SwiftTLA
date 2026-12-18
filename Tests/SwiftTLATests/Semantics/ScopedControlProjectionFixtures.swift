import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScopedControlProjectionMachine {
    @Process("algorithm")
    static func run() async throws {
        try await start()
        try await outer()
        try await finish()
    }

    func start() {}

    mutating func outer() async {
        await outerEnter()
        await inner()
        await resume()
    }

    @TLAName("enter")
    func outerEnter() {}

    func resume() {}

    mutating func inner() async {
        await innerEnter()
    }

    @TLAName("enter")
    func innerEnter() {}

    func finish() {}
}
