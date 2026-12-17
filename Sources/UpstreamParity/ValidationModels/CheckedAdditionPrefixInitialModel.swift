import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct CheckedAdditionPrefixInitialModel {
    private static let maximum = 9_223_372_036_854_775_807

    package var first = 1
    package var second: Int
    package var last: Int

    init() {
        second = first + 2
        last = second + Self.maximum
    }

    @Process("algorithm", label: "CheckedAdditionPrefixInitial")
    static func run() async throws {
        try await stay()
    }

    @TLAName("stay") mutating func stay() {
        first = last
        second = last
        last = first
    }

    package static func scenarios() -> [Machine.ValidationScenario] {
        [.run("validation", label: "Initial overflow", checking: [])]
    }
}
