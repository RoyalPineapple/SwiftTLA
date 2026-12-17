import SwiftTLA
import SwiftTLAMacros

/// A fair process with one guarded turn. The compiler adds the `Terminating` case for the finished process.
@TLAModel
struct ImplicitTerminationCounter {
    var value: Int = 0

    @Process("counter")
    static func run() async throws {
        try await advance()
    }

    mutating func advance() throws {
        try require(value < 5)
        value += 1
    }

    @Fairness var progress: FairnessRule<Action> { .weak(.next) }
}
