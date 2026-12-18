import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OptionalLookupTurn {
    private(set) var key: Int = anyOf(1...3)
    private(set) var flags: [Int: Bool] = [1: true, 2: false]
    private(set) var choices = 0
    private(set) var total = 0

    @Process("Lookup")
    private static func run() async throws {
        while let left = try await choose() {
            if left {
                try await takeLeft()
            } else {
                try await takeRight()
            }
        }
        try await finish()
    }

    private mutating func choose() -> Bool? {
        if choices == 0 {
            total = 4
            return .some(flags[key]!)
        } else if choices == 1 {
            return false
        } else {
            return nil
        }
    }

    private mutating func takeLeft() {
        choices += 1
        total += 1
    }

    private mutating func takeRight() {
        choices += 1
        total += 2
    }

    private func finish() {}
}
