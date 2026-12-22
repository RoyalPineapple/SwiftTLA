import Foundation
import SwiftTLA
import SwiftTLAMacros
import Testing

/// A switch on a chosen value and a later `if` on it each give the turn arms, numbered in source order.
@TLAName("ChoiceArmLocations") @TLAModel
struct ChoiceArmLocationModel {
    private(set) var value = 0

    @TLAName("arms") @Process
    private static func run() async throws {
        try await choose()
    }

    @Step private mutating func choose() throws {
        let pick = try #oneOf([0, 1])
        switch pick {
        case 0: value = 1 // arm: case
        default: value = 2 // arm: default
        }
        if pick == 0 { // arm: if
            value += 10
        } else { // arm: else
            value += 20
        }
    }
}

struct ChoiceArmLocationTests {
    @Test("Every arm of a choice in a turn has its location, in source order")
    func armsInSourceOrder() throws {
        let lines = try String(contentsOf: testSourceFile("ChoiceArmLocationTests.swift"), encoding: .utf8)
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
