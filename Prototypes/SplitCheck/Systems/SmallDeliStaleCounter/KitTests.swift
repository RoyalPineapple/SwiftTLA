import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// SmallDeliStaleCounter through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ were written by the old rules (DESIGN.md, "What the prototype code does today").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("DeliWithKitchenStandIn") { try await #check(DeliWithKitchenStandIn.self) })
    let member = await PieceCheck.quietly("KitchenHarness") { try await #check(KitchenHarness.self) }
    let split = SplitCheck(
        system: "SmallDeliStaleCounter", holder: holder, holderStart: try DeliWithKitchenStandIn.Machine.initialMachines(),
        member: member, memberStart: try KitchenHarness.Machine.initialMachines(),
        standInStart: try KitchenStandIn.Machine.initialMachines(), fullStart: try Deli.Machine.initialMachines(),
        memberName: "Kitchen", role: "kitchen",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()))
    let table = try await split.verdicts { await PieceCheck.quietly("Deli") { try await #check(Deli.self) } }
    print("KITTABLE SmallDeliStaleCounter\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
    // The counter bags by the last item ordered: the deli's side finds rightSandwich failing, and replay finds a run
    // of the full system that breaks it.
    let row = try #require(table.row("rightSandwich"))
    #expect(row.decided == .replayed)
    #expect(row.verdict == .violated)
    #expect(row.fullVerdict == .violated)
    // The kit's own breadth-first search finds a counterexample as short as the report's.
    let own = try shortestCounterexample(to: "rightSandwich", from: DeliWithKitchenStandIn.Machine.initialMachines())
    #expect(own != nil && own?.count == holder.counterexample(for: "rightSandwich")?.count)
}
