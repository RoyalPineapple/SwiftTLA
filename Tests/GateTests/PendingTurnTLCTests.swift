import Foundation
import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    // TLC on the export is the reference for a pending turn that changes nothing: it is no step. `PendingTurnTests`
    // expects the Swift checker and the app's machine to give the same answers.

    private func pendingTurnModel(_ name: String) throws -> SwiftTLACheckedModel.Model {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/PendingTurnFixtures.swift")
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

    @Test func anOutputOnOneBranchBeforeAWaitIsAStep() throws {
        // The holder hears the member's output on the loud path: TLC reaches `hears`, as the checker does.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(try pendingTurnModel("PendingHearer"), in: directory, reaching: "hears")
        #expect(status != 0 && log.contains("Invariant hears_unreached is violated"), "\(log)")
        // Seven states, as `PendingTurnTests` counts: the loud wait that pinged is a state of its own.
        let half = try graph(try pendingTurnModel("PendingHalfOutput"), count: 7)
        #expect(half.filter { $0.contains("-> ") }.count == 13, "\(half.sorted())")
    }

    @Test func anOwnedMembersLoopThatChangesNothingLeavesTheHolderOpen() throws {
        // Looping, unlocked, finished: the holder's input is open while the member's turn changes nothing.
        _ = try graph(try pendingTurnModel("LoopingOwnedMember"), count: 3)
    }

    @Test func clearingTheRequestsIsNoFairStep() throws {
        // `finishes` holds: a poll that only clears the output of `flip` does not satisfy the strong fairness.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(try pendingTurnModel("LoopAfterOutput"), in: directory)
        #expect(status == 0, "\(log)")
    }
}

