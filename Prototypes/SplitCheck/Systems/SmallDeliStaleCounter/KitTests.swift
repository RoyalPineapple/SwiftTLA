import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// SmallDeliStaleCounter through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("DeliWithKitchenStandIn") { try await #check(DeliWithKitchenStandIn.self) })
    let member = await PieceCheck.quietly("KitchenHarness") { try await #check(KitchenHarness.self) }
    let split = SplitCheck(
        system: "SmallDeliStaleCounter", holder: holder, holderStart: try DeliWithKitchenStandIn.Machine.initialMachines(),
        member: member, memberStart: try KitchenHarness.Machine.initialMachines(),
        standInStart: try KitchenStandIn.Machine.initialMachines(), fullStart: try Deli.Machine.initialMachines(),
        memberName: "Kitchen", role: "kitchen",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Kitchen"),
        // The any-sender kitchen harness has more than 100,000 states (a sweep to 400,000 did not finish in 20 minutes;
        // the full deli has 137,843; RESULTS.md), so the kit's searches stop here and say so: P1 and P3 fail at the limit and the
        // harness sweep is incomplete. 250,000 still covers the full sweep of SmallDeliStaleCounter (214,505 states).
        replayLimit: 250_000, premiseLimit: 250_000)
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
