import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamOutbox through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("RingerWithBellStandIn") { try await #check(RingerWithBellStandIn.self) })
    let member = await PieceCheck.quietly("BellHarness") { try await #check(BellHarness.self) }
    let split = SplitCheck(
        system: "RedTeamOutbox", holder: holder, holderStart: try RingerWithBellStandIn.Machine.initialMachines(),
        member: member, memberStart: try BellHarness.Machine.initialMachines(),
        standInStart: try BellStandIn.Machine.initialMachines(), fullStart: try Ringer.Machine.initialMachines(),
        memberName: "Bell", role: "bell",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Bell"))
    let table = try await split.verdicts { await PieceCheck.quietly("Ringer") { try await #check(Ringer.self) } }
    print("KITTABLE RedTeamOutbox\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
