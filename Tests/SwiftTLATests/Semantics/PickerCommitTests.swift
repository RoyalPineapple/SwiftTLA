@testable import SwiftTLA
import Testing

struct PickerCommitTests {
    private struct Seed: RandomNumberGenerator {
        mutating func next() -> UInt64 { 119 }
    }

    @Test func aRejectionCannotChangeEitherFollowingDraw() throws {
        var seed = Seed()
        let live = ChoicePicker(using: &seed)
        let reference = ChoicePicker(using: &seed)
        let attempts = ChoicePicker.Attempts(live)
        for _ in 0..<4 {
            let rejected = attempts.take {
                _ = ChoicePicker.picking?.shuffled(9)
                return false
            }
            #expect(!rejected)
            let expected = reference.shuffled(9)
            var seen: [Int] = []
            let committed = attempts.take {
                seen = ChoicePicker.picking?.shuffled(9) ?? []
                return true
            }
            #expect(committed)
            #expect(seen == expected)
            #expect(live.index(below: 9) == reference.index(below: 9))
        }
    }
}
