import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SequentialCounter {
    var value = 0

    @Process("counter") mutating func count() async throws {
        try await advance()
    }

    mutating func advance() throws {
        try require(value < 5)
        value += 1
    }
}
