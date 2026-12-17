// Example ID: generated-machine-bounded-model

import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BoundedCounter {
    var value = 0

    @Process("boundedCounter") mutating func count() async throws {
        try await advance()
    }

    mutating func advance() throws {
        try require(value < 1)
        value += 1
    }
}
