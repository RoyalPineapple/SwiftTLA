@testable import CheckFixtures
import Foundation
import SwiftTLA
import Testing

struct ChoiceArmLocationTests {
    @Test("Every arm of a choice in a turn has its location, in source order")
    func armsInSourceOrder() throws {
        let lines = try String(contentsOf: testSourceFile("../CheckFixtures/ChoiceArmLocationFixtures.swift"), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
        let expected = ["case", "default", "if", "else"].compactMap { arm in
            lines.firstIndex { $0.hasSuffix("// arm: \(arm)") }.map { $0 + 1 }
        }
        try #require(expected.count == 4)
        let locations = ChoiceArmLocationModel.Machine.authoredBranchLocations
        #expect(locations.keys.sorted() == Array(0..<locations.count))
        #expect(locations.sorted { $0.key < $1.key }.map(\.value.line) == expected)
    }
}
