import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamReserve through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ were written by the old rules (DESIGN.md, "What the prototype code does today").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("ShopWithStockStandIn") { try await #check(ShopWithStockStandIn.self) })
    let member: PieceCheck? = nil  // no harness could be written (Split/StockHarness.swift)
    let split = SplitCheck(
        system: "RedTeamReserve", holder: holder, holderStart: try ShopWithStockStandIn.Machine.initialMachines(),
        member: member, memberStart: [ShopWithStockStandIn.Machine](),
        standInStart: try StockStandIn.Machine.initialMachines(), fullStart: try Shop.Machine.initialMachines(),
        memberName: "Stock", role: "stock",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()))
    let table = try await split.verdicts { await PieceCheck.quietly("Shop") { try await #check(Shop.self) } }
    print("KITTABLE RedTeamReserve\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
