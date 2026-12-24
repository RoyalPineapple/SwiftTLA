import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SL8 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("WaiterWithResponderStandIn") { try await #check(WaiterWithResponderStandIn.self) })
    let member = await PieceCheck.quietly("ResponderHarness") { try await #check(ResponderHarness.self) }
    let split = SplitCheck(
        system: "CatalogSL8", holder: holder, holderStart: try WaiterWithResponderStandIn.Machine.initialMachines(),
        member: member, memberStart: try ResponderHarness.Machine.initialMachines(),
        standInStart: try ResponderStandIn.Machine.initialMachines(), fullStart: try Waiter.Machine.initialMachines(),
        memberName: "Responder", role: "responder",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Waiter") { try await #check(Waiter.self) } }
    print("KITTABLE CatalogSL8\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
