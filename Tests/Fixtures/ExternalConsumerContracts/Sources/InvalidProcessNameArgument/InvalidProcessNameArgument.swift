import SwiftTLA
import SwiftTLAMacros

// The old spelling of a process name: a leftover is a compile error that shows `@TLAName`.
@TLAModel
struct InvalidProcessNameArgument {
    private(set) var count = 0

    @Process("Counter") private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() { count += 1 }
}
