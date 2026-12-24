import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SS4 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("ReaderWithRegisterStandIn") { try await #check(ReaderWithRegisterStandIn.self) })
    let member = await PieceCheck.quietly("RegisterHarness") { try await #check(RegisterHarness.self) }
    let split = SplitCheck(
        system: "CatalogSS4", holder: holder, holderStart: try ReaderWithRegisterStandIn.Machine.initialMachines(),
        member: member, memberStart: try RegisterHarness.Machine.initialMachines(),
        standInStart: try RegisterStandIn.Machine.initialMachines(), fullStart: try Reader.Machine.initialMachines(),
        memberName: "Register", role: "register",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Reader") { try await #check(Reader.self) } }
    print("KITTABLE CatalogSS4\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
