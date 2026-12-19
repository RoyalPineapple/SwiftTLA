import SwiftTLA
import SwiftTLAMacros

@TLAName("OrderedOverflow") @TLAModel
package struct OrderedOverflowModel {
    private(set) package var count = 9_223_372_036_854_775_806
    private(set) package var next = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await advance()
    }

    @TLAName("advance") @Step private mutating func advance() {
        next = count + 1
        count = next + 1
    }
}
