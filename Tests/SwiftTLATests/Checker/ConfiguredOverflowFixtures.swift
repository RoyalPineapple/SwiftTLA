import SwiftTLA
import SwiftTLAMacros

/// Adding the configured increment to the largest integer overflows, with the operands in Swift's order.
@TLAModel struct ConfiguredOverflowAccumulator {
    let increment: Int
    private(set) var value: Int = 9_223_372_036_854_775_807

    @TLAName("accumulate") @Process private static func run() async throws {
        while true { try await add() }
    }

    @Step private mutating func add() { value += increment }
}
