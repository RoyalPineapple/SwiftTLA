import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScopedControlProjectionMachine {
    @Process("algorithm")
    static func run() async throws {
        try await start()
        try await finish()
    }

    mutating func start() async { await outer() }

    @Procedure
    mutating func outer() async {
        await outerEnter()
        await resume()
    }

    @TLAName("enter")
    mutating func outerEnter() { inner() }

    func resume() {}

    @Procedure
    @TLAName("enter")
    func inner() {}

    func finish() {}
}
