import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ImmediateOptionalProcess {
    private(set) var choices = 0
    private(set) var total = 0

    @TLAName("ImmediateOptional") @Process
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

    @Step private mutating func choose() -> Bool? {
        choices += 1
        if choices == 1 {
            return .some(choices > 0)
        } else if choices == 2 {
            return choices < 2
        } else {
            return nil
        }
    }

    @Step private mutating func takeLeft() { total += 1 }
    @Step private mutating func takeRight() { total += 2 }
    @Step private func finish() {}
}
