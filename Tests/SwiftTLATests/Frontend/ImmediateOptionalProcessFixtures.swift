import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ImmediateOptionalProcess {
    private(set) var choices = 0
    private(set) var total = 0

    @Process("ImmediateOptional")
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
        choices += 1
        if choices == 1 {
            return .some(choices > 0)
        } else if choices == 2 {
            return choices < 2
        } else {
            return nil
        }
    }

    private mutating func takeLeft() { total += 1 }
    private mutating func takeRight() { total += 2 }
    private func finish() {}
}
