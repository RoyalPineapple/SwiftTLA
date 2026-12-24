import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SS1 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("ClientWithWorkerStandIn") { try await #check(ClientWithWorkerStandIn.self) })
    let member = await PieceCheck.quietly("WorkerHarness") { try await #check(WorkerHarness.self) }
    let split = SplitCheck(
        system: "CatalogSS1", holder: holder, holderStart: try ClientWithWorkerStandIn.Machine.initialMachines(),
        member: member, memberStart: try WorkerHarness.Machine.initialMachines(),
        standInStart: try WorkerStandIn.Machine.initialMachines(), fullStart: try Client.Machine.initialMachines(),
        memberName: "Worker", role: "worker",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Client") { try await #check(Client.self) } }
    print("KITTABLE CatalogSS1\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
