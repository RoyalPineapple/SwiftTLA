import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScopedControlProjectionMachine {
    @Process("algorithm")
    mutating func run() async {
        await start()
        await finish()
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
