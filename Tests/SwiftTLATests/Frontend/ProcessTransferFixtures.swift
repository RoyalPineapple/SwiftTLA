import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProcessTransfer {
    var prepared = 0
    var debit = 8
    var credit: Int = anyOf(Set<Int>([41, 9_223_372_036_854_775_807]))
    var settled = 0

    @Process("Payment")
    static func moveFunds() async throws {
        try await prepare()
        try await transfer()
        try await settle()
    }

    mutating func prepare() -> Progress<Void> {
        if prepared == 0 {
            prepared = 1
            return .pending
        } else {
            prepared = 2
            return .completed()
        }
    }

    mutating func transfer() {
        debit = 7
        credit += 1
    }

    mutating func settle() { settled = 1 }
}
