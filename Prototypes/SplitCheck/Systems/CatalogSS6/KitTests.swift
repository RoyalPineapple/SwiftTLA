import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SS6 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("RetryingClientWithServerStandIn") { try await #check(RetryingClientWithServerStandIn.self) })
    let member = await PieceCheck.quietly("ServerHarness") { try await #check(ServerHarness.self) }
    let split = SplitCheck(
        system: "CatalogSS6", holder: holder, holderStart: try RetryingClientWithServerStandIn.Machine.initialMachines(),
        member: member, memberStart: try ServerHarness.Machine.initialMachines(),
        standInStart: try ServerStandIn.Machine.initialMachines(), fullStart: try RetryingClient.Machine.initialMachines(),
        memberName: "Server", role: "server",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("RetryingClient") { try await #check(RetryingClient.self) } }
    print("KITTABLE CatalogSS6\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
