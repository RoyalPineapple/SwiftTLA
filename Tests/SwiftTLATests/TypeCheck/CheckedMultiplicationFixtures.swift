import SwiftTLA
import SwiftTLAMacros

/// One turn doubles `count`. Two of the three starts overflow; the export keeps the overflow check for them.
@TLAModel(named: "CheckedMultiplicationOverflow")
struct CheckedMultiplicationOverflow {
    var count: Int = anyOf(Set([3, 9_223_372_036_854_775_807, -9_223_372_036_854_775_807]))

    @Process("algorithm", label: "CheckedMultiplicationOverflow")
    static func run() async throws {
        try await advance()
    }

    mutating func advance() {
        // A model step reads `+=` and `-=` only, so the product is written out.
        // swiftlint:disable:next shorthand_operator
        count = count * 2
    }
}
