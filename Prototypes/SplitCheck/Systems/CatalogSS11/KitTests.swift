import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SS11 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("CounterWithKitchenStandIn") { try await #check(CounterWithKitchenStandIn.self) })
    let member = await PieceCheck.quietly("KitchenHarness") { try await #check(KitchenHarness.self) }
    let split = SplitCheck(
        system: "CatalogSS11", holder: holder, holderStart: try CounterWithKitchenStandIn.Machine.initialMachines(),
        member: member, memberStart: try KitchenHarness.Machine.initialMachines(),
        standInStart: try KitchenStandIn.Machine.initialMachines(), fullStart: try Counter.Machine.initialMachines(),
        memberName: "Kitchen", role: "kitchen",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Counter") { try await #check(Counter.self) } }
    print("KITTABLE CatalogSS11\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
