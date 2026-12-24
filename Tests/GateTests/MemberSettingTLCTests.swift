import Foundation
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// The holder's claim about its member's setting holds in TLC, and a claim that gets the setting wrong fails.
    /// Hand count: the meter counts 0 through `limit`, one state each.
    @Test func aHolderReadsItsMembersSettings() throws {
        for limit in [1, 3] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let held = try runTLC(MemberSettingGateTests.panel(), in: directory, constants: ["limit": limit])
            #expect(held.status == 0, "\(held.stdout)")
            #expect(held.stdout.contains(" \(limit + 1) distinct states found"), "\(held.stdout)")
            let wrong = try MemberSettingGateTests.panel(MemberSettingGateTests.source(claim: "meter.limit == limit + 1"))
            let broken = try runTLC(wrong, in: directory, constants: ["limit": limit])
            #expect(broken.status != 0 && broken.stdout.contains("withinLimit is violated"), "\(broken.stdout)")
        }
    }
}

extension CheckedOutputTLCTests {
    /// Two keys start marked with the same value, so counting the set of values would see one and fail both claims.
    /// Hand count: clearing seat 1, seat 2, or both, from the start: four states.
    @Test func countedValuesCountEachKey() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try runTLC(ValuesCountGateTests.seats(), in: directory)
        #expect(run.status == 0, "\(run.stdout)")
        #expect(run.stdout.contains(" 4 distinct states found"), "\(run.stdout)")
    }
}
