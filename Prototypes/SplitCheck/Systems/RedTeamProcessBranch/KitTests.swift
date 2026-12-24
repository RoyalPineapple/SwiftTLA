import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamProcessBranch through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("RoomWithLampStandIn") { try await #check(RoomWithLampStandIn.self) })
    let member = await PieceCheck.quietly("LampHarness") { try await #check(LampHarness.self) }
    let split = SplitCheck(
        system: "RedTeamProcessBranch", holder: holder, holderStart: try RoomWithLampStandIn.Machine.initialMachines(),
        member: member, memberStart: try LampHarness.Machine.initialMachines(),
        standInStart: try LampStandIn.Machine.initialMachines(), fullStart: try Room.Machine.initialMachines(),
        memberName: "Lamp", role: "lamp",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Lamp"))
    let table = try await split.verdicts { await PieceCheck.quietly("Room") { try await #check(Room.self) } }
    print("KITTABLE RedTeamProcessBranch\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
