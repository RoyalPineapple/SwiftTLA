import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OptionalLookupTurn {
    var key: Int = anyOf(1...3)
    var flags: [Int: Bool] = [1: true, 2: false]
    var choices = 0
    var total = 0

    @Process("Lookup")
    static func run() async throws {
        while let left = try await choose() {
            if left {
                try await takeLeft()
            } else {
                try await takeRight()
            }
        }
        try await finish()
    }

    mutating func choose() -> Bool? {
        if choices == 0 {
            total = 4
            return .some(flags[key]!)
        } else if choices == 1 {
            return false
        } else {
            return nil
        }
    }

    mutating func takeLeft() {
        choices += 1
        total += 1
    }

    mutating func takeRight() {
        choices += 1
        total += 2
    }

    func finish() {}
}
