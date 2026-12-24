import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SS5 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("ShopWithStoreStandIn") { try await #check(ShopWithStoreStandIn.self) })
    let member = await PieceCheck.quietly("StoreHarness") { try await #check(StoreHarness.self) }
    let split = SplitCheck(
        system: "CatalogSS5", holder: holder, holderStart: try ShopWithStoreStandIn.Machine.initialMachines(),
        member: member, memberStart: try StoreHarness.Machine.initialMachines(),
        standInStart: try StoreStandIn.Machine.initialMachines(), fullStart: try Shop.Machine.initialMachines(),
        memberName: "Store", role: "store",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Shop") { try await #check(Shop.self) } }
    print("KITTABLE CatalogSS5\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
