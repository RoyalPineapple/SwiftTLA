import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// A step that writes the value a field already holds is a stutter to TLC, as it is to the run, which does not
    /// count it (`SettleCheckTests.sameValueWrites`): TLC's graph has no edge for it, and the model settles.
    @Test func sameValueWritesStutter() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Semantics/LiveMachineFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        // Counted by hand: the start, then each count from 0 to 33,000; the start, then the set with 0, 1, 2 or 3
        // members. Writing the cap, or 0 into the full set, adds no state.
        for (name, states) in [("CappedHost", 33_002), ("CollectorHost", 5)] {
            let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, log, _) = try runTLC(model, in: directory, heap: "2g")
            #expect(status == 0, "\(name): \(log)")
            #expect(log.contains(" \(states) distinct states found"), "\(name): \(log)")
        }
    }

    /// A member turn that can only write the value it holds keeps no one from an input, so a holder settled that way
    /// takes its next input, as the Swift checker and the run both allow: `RePokeHost` is poked twice.
    @Test func aStutteringMemberTurnLeavesItsHolderFree() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Semantics/LiveMachineFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == "RePokeHost" }, "\(result.diagnostics)")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (_, log, _) = try runTLC(model, in: directory)
        // The export's busy guard asks `ENABLED` of the member's turn, which a stutter keeps true, so TLC never takes
        // the second poke. PR 654 asks it of the turn's moves only.
        withKnownIssue("The export's busy guard counts a stuttering member turn (PR 654 fixes it)") {
            #expect(log.contains("Invariant pokedOnce is violated"), "\(log)")
        }
    }
}
