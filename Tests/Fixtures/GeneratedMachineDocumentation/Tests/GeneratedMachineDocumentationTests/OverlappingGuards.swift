import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OverlappingGuards {
    private(set) var value: Int = anyOf(0...2)

    @Process("choices") private static func choices() async throws { try await pick() }

    @Step private mutating func pick() throws {
        let choice = try oneOf(3...5)
        if choice == 3 {
            try require(value == 0)
        } else if choice == 4 {
            try require(value < 2)
        } else {
            try require(value == 1)
            try require(1 / value > 0)
        }
        value = choice
    }
}
