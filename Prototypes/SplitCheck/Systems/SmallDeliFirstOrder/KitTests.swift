import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// SmallDeliFirstOrder through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ were written by the old rules (DESIGN.md, "What the prototype code does today").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("DeliWithKitchenStandIn") { try await #check(DeliWithKitchenStandIn.self) })
    let member = await PieceCheck.quietly("KitchenHarness") { try await #check(KitchenHarness.self) }
    let split = SplitCheck(
        system: "SmallDeliFirstOrder", holder: holder, holderStart: try DeliWithKitchenStandIn.Machine.initialMachines(),
        member: member, memberStart: try KitchenHarness.Machine.initialMachines(),
        standInStart: try KitchenStandIn.Machine.initialMachines(), fullStart: try Deli.Machine.initialMachines(),
        memberName: "Kitchen", role: "kitchen",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()))
    let table = try await split.verdicts { await PieceCheck.quietly("Deli") { try await #check(Deli.self) } }
    print("KITTABLE SmallDeliFirstOrder\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
    // The stand-in may refuse the first order; the real kitchen, which starts with stock, never does. Replay finds no
    // such run in the full system, and the full check holds.
    #expect(holder.verdict(of: "firstOrderIsTaken") == .violated)
    let row = try #require(table.row("firstOrderIsTaken"))
    #expect(row.replay == .notFound(statesSearched: row.replay?.statesSearched ?? -1))
    #expect(row.decided == .full)
    #expect(row.verdict == .held)
}
