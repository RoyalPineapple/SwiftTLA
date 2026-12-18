import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProcessTransfer {
    private(set) var prepared = 0
    private(set) var debit = 8
    private(set) var credit: Int = #anyOf(Set<Int>([41, 9_223_372_036_854_775_807]))
    private(set) var settled = 0

    @TLAName("Payment") @Process
    private static func moveFunds() async throws {
        try await prepare()
        try await transfer()
        try await settle()
    }

    @Step private mutating func prepare() -> Progress<Void> {
        if prepared == 0 {
            prepared = 1
            return .pending
        } else {
            prepared = 2
            return .completed()
        }
    }

    @Step private mutating func transfer() {
        debit = 7
        credit += 1
    }

    @Step private mutating func settle() { settled = 1 }
}
