import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamReserve through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. split-gen refuses this wall (a typed request); Split/ holds the hand-written holder side and stand-in of the old
/// rules, and no harness, so every claim goes to the full check.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("ShopWithStockStandIn") { try await #check(ShopWithStockStandIn.self) })
    let member: PieceCheck? = nil  // no harness could be written (Split/StockHarness.swift)
    let split = SplitCheck(
        system: "RedTeamReserve", holder: holder, holderStart: try ShopWithStockStandIn.Machine.initialMachines(),
        member: member, memberStart: [ShopWithStockStandIn.Machine](),
        standInStart: try StockStandIn.Machine.initialMachines(), fullStart: try Shop.Machine.initialMachines(),
        memberName: "Stock", role: "stock",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Stock"))
    let table = try await split.verdicts { await PieceCheck.quietly("Shop") { try await #check(Shop.self) } }
    print("KITTABLE RedTeamReserve\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
