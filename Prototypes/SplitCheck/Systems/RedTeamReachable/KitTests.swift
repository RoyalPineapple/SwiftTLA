import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamReachable through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("PlayerWithCoinStandIn") { try await #check(PlayerWithCoinStandIn.self) })
    let member = await PieceCheck.quietly("CoinHarness") { try await #check(CoinHarness.self) }
    let split = SplitCheck(
        system: "RedTeamReachable", holder: holder, holderStart: try PlayerWithCoinStandIn.Machine.initialMachines(),
        member: member, memberStart: try CoinHarness.Machine.initialMachines(),
        standInStart: try CoinStandIn.Machine.initialMachines(), fullStart: try Player.Machine.initialMachines(),
        memberName: "Coin", role: "coin",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Coin"))
    let table = try await split.verdicts { await PieceCheck.quietly("Player") { try await #check(Player.self) } }
    print("KITTABLE RedTeamReachable\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
