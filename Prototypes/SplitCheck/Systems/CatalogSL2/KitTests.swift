import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SL2 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("SourceWithMiddleStandIn") { try await #check(SourceWithMiddleStandIn.self) })
    let member = await PieceCheck.quietly("MiddleHarness") { try await #check(MiddleHarness.self) }
    let split = SplitCheck(
        system: "CatalogSL2", holder: holder, holderStart: try SourceWithMiddleStandIn.Machine.initialMachines(),
        member: member, memberStart: try MiddleHarness.Machine.initialMachines(),
        standInStart: try MiddleStandIn.Machine.initialMachines(), fullStart: try Source.Machine.initialMachines(),
        memberName: "Middle", role: "middle",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Source") { try await #check(Source.self) } }
    print("KITTABLE CatalogSL2\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
