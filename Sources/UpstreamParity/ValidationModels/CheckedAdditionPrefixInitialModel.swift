import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct CheckedAdditionPrefixInitialModel {
    private static let maximum = 9_223_372_036_854_775_807

    private(set) package var first = 1
    private(set) package var second: Int
    private(set) package var last: Int

    init() {
        second = first + 2
        last = second + Self.maximum
    }

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await stay()
    }

    @TLAName("stay") @Step private mutating func stay() {
        first = last
        second = last
        last = first
    }
}

extension CheckedAdditionPrefixInitialModel {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [.init("validation", label: "Initial overflow", checking: [])]
    }
}
