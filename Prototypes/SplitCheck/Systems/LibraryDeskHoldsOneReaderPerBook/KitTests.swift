import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// LibraryDeskHoldsOneReaderPerBook through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ were written by the old rules (DESIGN.md, "What the prototype code does today").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("DeskWithCatalogueStandIn") { try await #check(DeskWithCatalogueStandIn.self) })
    let member = await PieceCheck.quietly("CatalogueHarness") { try await #check(CatalogueHarness.self) }
    let split = SplitCheck(
        system: "LibraryDeskHoldsOneReaderPerBook", holder: holder, holderStart: try DeskWithCatalogueStandIn.Machine.initialMachines(),
        member: member, memberStart: try CatalogueHarness.Machine.initialMachines(),
        standInStart: try CatalogueStandIn.Machine.initialMachines(), fullStart: try Desk.Machine.initialMachines(),
        memberName: "Catalogue", role: "catalogue",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()))
    let table = try await split.verdicts { await PieceCheck.quietly("Desk") { try await #check(Desk.self) } }
    print("KITTABLE LibraryDeskHoldsOneReaderPerBook\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
