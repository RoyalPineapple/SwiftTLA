// Example ID: generated-machine-bounded-model

import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BoundedCounter {
    private(set) var value = 0

    @Process("boundedCounter") private static func count() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try require(value < 1)
        value += 1
    }
}
