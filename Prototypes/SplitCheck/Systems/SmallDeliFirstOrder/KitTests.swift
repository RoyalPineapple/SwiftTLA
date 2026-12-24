import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// SmallDeliFirstOrder through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("DeliWithKitchenStandIn") { try await #check(DeliWithKitchenStandIn.self) })
    let member = await PieceCheck.quietly("KitchenHarness") { try await #check(KitchenHarness.self) }
    let split = SplitCheck(
        system: "SmallDeliFirstOrder", holder: holder, holderStart: try DeliWithKitchenStandIn.Machine.initialMachines(),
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
