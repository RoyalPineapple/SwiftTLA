import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamRefusal through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("WalkerWithTurnstileStandIn") { try await #check(WalkerWithTurnstileStandIn.self) })
    let member = await PieceCheck.quietly("TurnstileHarness") { try await #check(TurnstileHarness.self) }
    let split = SplitCheck(
        system: "RedTeamRefusal", holder: holder, holderStart: try WalkerWithTurnstileStandIn.Machine.initialMachines(),
        member: member, memberStart: try TurnstileHarness.Machine.initialMachines(),
        standInStart: try TurnstileStandIn.Machine.initialMachines(), fullStart: try Walker.Machine.initialMachines(),
        memberName: "Turnstile", role: "turnstile",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Turnstile"))
    let table = try await split.verdicts { await PieceCheck.quietly("Walker") { try await #check(Walker.self) } }
    print("KITTABLE RedTeamRefusal\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
