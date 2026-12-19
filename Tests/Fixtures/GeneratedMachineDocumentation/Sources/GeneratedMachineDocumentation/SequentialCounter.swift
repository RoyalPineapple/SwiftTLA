import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SequentialCounter {
    private(set) var value = 0

    @TLAName("counter") @Process private static func count() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try #when(value < 5)
        value += 1
    }
}
