import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SequentialCounter {
    private(set) var value = 0

    @Process("counter") private static func count() async throws {
        try await advance()
    }

    private mutating func advance() throws {
        try require(value < 5)
        value += 1
    }
}
