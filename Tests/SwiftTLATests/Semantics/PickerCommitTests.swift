@testable import SwiftTLA
import Testing

struct PickerCommitTests {
    private struct Seed: RandomNumberGenerator {
        mutating func next() -> UInt64 { 119 }
    }

    @Test func aNestedSeededStepDoesNotInheritTheSendersStrictChoicePolicy() throws {
        let start = try RandomStop(configuredWith: .init())
        var standalone = start
        var nested = start
        var seed = Seed()
        try standalone.step(.drive, using: &seed)
        var visits = 0
        try forEachSuccessor(of: start, resuming: .init(picking: nil), { _, strict in
            try nested.step(.drive, using: &seed)
            #expect(strict.single)
            #expect(!strict.ambiguous)
            #expect(strict.run.withLock { $0.taken.isEmpty })
        }, { _, _ in visits += 1 })
        #expect(visits == 1)
        #expect(nested.snapshot == standalone.snapshot)
        #expect([1, 2, 4, 5].contains(nested.stop))
    }

    @Test func aRejectionCannotChangeEitherFollowingDraw() throws {
        var seed = Seed()
        let live = ChoicePicker(using: &seed)
        let reference = ChoicePicker(using: &seed)
        let attempts = ChoicePicker.Attempts(live)
        for _ in 0..<4 {
            let rejected = attempts.take { picker in
                _ = picker.shuffled(9)
                return false
            }
            #expect(!rejected)
            let expected = reference.shuffled(9)
            var seen: [Int] = []
            let committed = attempts.take { picker in
                seen = picker.shuffled(9)
                return true
            }
            #expect(committed)
            #expect(seen == expected)
            #expect(live.index(below: 9) == reference.index(below: 9))
        }
    }
}
