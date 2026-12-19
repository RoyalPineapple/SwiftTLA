import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct TypedCustomerTurn {
    private(set) public var ticket: Int = #anyOf(Set<Int>([7, 9_223_372_036_854_775_807]))
    private(set) public var trail: Int = 0
    private(set) public var receipt: Int = 0

    @TLAName("Customer") @Process private static func run() async throws {
        try await collect()
        try await finish()
    }

    @Step private mutating func collect() {
        trail = 19
        receipt = ticket + 1
    }

    @Step private mutating func finish() {
        trail = receipt
    }
}
