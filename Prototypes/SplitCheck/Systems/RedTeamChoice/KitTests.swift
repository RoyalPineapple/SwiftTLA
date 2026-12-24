import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamChoice through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("CookWithPantryStandIn") { try await #check(CookWithPantryStandIn.self) })
    let member = await PieceCheck.quietly("PantryHarness") { try await #check(PantryHarness.self) }
    let split = SplitCheck(
        system: "RedTeamChoice", holder: holder, holderStart: try CookWithPantryStandIn.Machine.initialMachines(),
        member: member, memberStart: try PantryHarness.Machine.initialMachines(),
        standInStart: try PantryStandIn.Machine.initialMachines(), fullStart: try Cook.Machine.initialMachines(),
        memberName: "Pantry", role: "pantry",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Pantry"))
    let table = try await split.verdicts { await PieceCheck.quietly("Cook") { try await #check(Cook.self) } }
    print("KITTABLE RedTeamChoice\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
