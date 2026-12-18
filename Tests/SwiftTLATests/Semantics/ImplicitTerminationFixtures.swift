import SwiftTLA
import SwiftTLAMacros

/// A fair process with one guarded turn. The compiler adds the `Terminating` case for the finished process.
@Fair
@TLAModel
struct ImplicitTerminationCounter {
    private(set) var value: Int = 0

    @Process("counter")
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try require(value < 5)
        value += 1
    }
}
