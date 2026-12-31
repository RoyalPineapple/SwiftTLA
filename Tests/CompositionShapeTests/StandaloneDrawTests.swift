import SwiftTLA
import Testing

struct StandaloneDrawTests {
    private struct Seed: RandomNumberGenerator {
        let value: UInt64
        mutating func next() -> UInt64 { value }
    }

    @Test func standaloneSchedulesEachMember() throws {
        for mode in [1, 2, 5] {
            var strict = try FamilyDrawSite(configuredWith: .init())
            let expected: [FamilyDrawSite.Output] = [.ran(member: mode == 2)]
            let result = try strict.sendTakingOnlyOutcome(.arm(mode: mode))
            #expect(result == expected)
            for seed in [UInt64(0), 3] {
                var machine = try FamilyDrawSite(configuredWith: .init())
                var random = Seed(value: seed)
                let events = try machine.send(.arm(mode: mode), using: &random)
                #expect(events == expected)
            }
        }
    }
}
