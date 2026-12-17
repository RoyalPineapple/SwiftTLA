import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct TypedCustomerTurn {
    public var ticket: Int = anyOf(Set<Int>([7, 9_223_372_036_854_775_807]))
    public var trail: Int = 0
    public var receipt: Int = 0

    @Process("Customer") public static func run() async throws {
        try await collect()
        try await finish()
    }

    mutating func collect() {
        trail = 19
        receipt = ticket + 1
    }

    mutating func finish() {
        trail = receipt
    }
}
