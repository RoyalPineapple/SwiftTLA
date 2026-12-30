import SwiftTLA
import Testing

struct OwnedFamilyDrawTests {
    private struct Seed: RandomNumberGenerator {
        let value: UInt64
        mutating func next() -> UInt64 { value }
    }

    // OrderPolicy.tla. Seeds 0 and 3 supply opposite binary rank tapes.
    // Only the first successful site consumes its starting rank.
    @Test(arguments: [UInt64(0), 3])
    func onlyASuccessfulFamilyConsumesItsStartingRank(_ seed: UInt64) throws {
        let first = seed == 0
        let rows: [(mode: Int, name: String, expected: [_CheckedSubject<FamilyDrawRoom>.Output])] = [
            (0, "off", [.secondRan(member: first)]),
            (1, "onlyA", [.firstRan(member: false), .secondRan(member: !first)]),
            (2, "onlyB", [.firstRan(member: true), .secondRan(member: !first)]),
            (3, "silent", [.secondRan(member: first)]),
            (4, "mixed", [.firstRan(member: true), .secondRan(member: !first)]),
            (5, "both", [.firstRan(member: first), .secondRan(member: !first)])
        ]
        for row in rows {
            var random = Seed(value: seed)
            var room = try _CheckedSubject<FamilyDrawRoom>(configuredWith: .init())
            let outputs = try room.send(.start(mode: row.mode), using: &random)
            #expect(outputs == row.expected, "\(row.name), seed \(seed)")
        }
    }
}
