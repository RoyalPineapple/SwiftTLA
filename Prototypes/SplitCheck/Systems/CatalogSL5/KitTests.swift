import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SL5 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("NodeZeroWithNodeOneStandIn") { try await #check(NodeZeroWithNodeOneStandIn.self) })
    let member = await PieceCheck.quietly("NodeOneHarness") { try await #check(NodeOneHarness.self) }
    let split = SplitCheck(
        system: "CatalogSL5", holder: holder, holderStart: try NodeZeroWithNodeOneStandIn.Machine.initialMachines(),
        member: member, memberStart: try NodeOneHarness.Machine.initialMachines(),
        standInStart: try NodeOneStandIn.Machine.initialMachines(), fullStart: try NodeZero.Machine.initialMachines(),
        memberName: "NodeOne", role: "one",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("NodeZero") { try await #check(NodeZero.self) } }
    print("KITTABLE CatalogSL5\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
