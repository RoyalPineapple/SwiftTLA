import Foundation
import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    // TLC on the export is the reference for a pending turn that changes nothing: it is no step. `PendingTurnTests`
    // expects the Swift checker and the app's machine to give the same answers.

    private func pendingTurnModel(_ name: String) throws -> SwiftTLACheckedModel.Model {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TestingTests/PendingTurnFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        return try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
    }

    @Test func aPendingTurnThatChangesNothingIsNoFairStep() throws {
        // The liveness claims hold: a wait after an output is no fair step, and an output alone is one.
        for name in ["PendingAfterOutput", "PendingAnnouncementListener"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, log, _) = try runTLC(try pendingTurnModel(name), in: directory)
            #expect(status == 0, "\(name): \(log)")
        }
    }

    @Test func anOwnedMembersWaitLeavesTheHolderOpen() throws {
        // Waiting, unlocked, finished. The holder's input is open while the member waits.
        let owned = try graph(try pendingTurnModel("PendingOwnedMember"), count: 3)
        #expect(owned.filter { $0.contains("-> ") && !$0.contains(" -Terminating-> ") }.count == 2)
    }

    @Test func aLoneWaitHasNoSelfLoop() throws {
        // Nine states: three pokes, closed, open and waiting, or finished. Twelve moves and no waiting self-loop.
        let lone = try graph(try pendingTurnModel("PendingLoneWait"), count: 9)
        let moves = lone.filter { $0.contains("-> ") && !$0.contains(" -Terminating-> ") }
        #expect(moves.count == 12, "\(moves.sorted())")
        #expect(!moves.contains { edge in
            let ends = edge.components(separatedBy: "-> ")
            return ends.count == 2 && ends[0].hasPrefix(ends[1] + " -")
        }, "\(moves.sorted())")
    }
}
