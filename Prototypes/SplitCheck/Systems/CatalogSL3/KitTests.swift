import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SL3 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("PingerWithPongerStandIn") { try await #check(PingerWithPongerStandIn.self) })
    let member = await PieceCheck.quietly("PongerHarness") { try await #check(PongerHarness.self) }
    let split = SplitCheck(
        system: "CatalogSL3", holder: holder, holderStart: try PingerWithPongerStandIn.Machine.initialMachines(),
        member: member, memberStart: try PongerHarness.Machine.initialMachines(),
        standInStart: try PongerStandIn.Machine.initialMachines(), fullStart: try Pinger.Machine.initialMachines(),
        memberName: "Ponger", role: "ponger",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Pinger") { try await #check(Pinger.self) } }
    print("KITTABLE CatalogSL3\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
