import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "OrderedOverflow")
package struct OrderedOverflowModel {
    private(set) package var count = 9_223_372_036_854_775_806
    private(set) package var next = 0

    @Process("algorithm", label: "OrderedOverflow")
    private static func run() async throws {
        try await advance()
    }

    @TLAName("advance") @Step private mutating func advance() {
        next = count + 1
        count = next + 1
    }
}
