import SplitCheckKit
import SplitShared
import SwiftTLA
import SwiftTLATesting
import Testing

/// The stand-in may refuse the first order; the real kitchen, which starts with stock, never does. The deli's side
/// finds firstOrderIsTaken failing, replay finds no such run in the full system, and the fallback full check holds.
@Test func falseFindingFallsBackToFullCheck() async throws {
    let holder = try await PieceCheck.run("DeliWithKitchenStandIn") {
        try await #check(DeliWithKitchenStandIn.self, failing: \.firstOrderIsTaken, \.everyBuzzerComesBack)
    }
    let member = try await PieceCheck.run("KitchenHarness") { try await #check(KitchenHarness.self) }
    let split = SplitCheck(holder: holder, holderStart: try DeliWithKitchenStandIn.Machine.initialMachines(),
                           member: member, memberStart: try KitchenHarness.Machine.initialMachines(),
                           fullStart: try Deli.Machine.initialMachines(), memberName: "Kitchen")
    let table = try await split.verdicts(compareWithFull: true) {
        try await PieceCheck.run("Deli") { try await #check(Deli.self) }
    }
    print("TABLE SmallDeliFirstOrder\n\(table.markdown)\nENDTABLE")
    #expect(holder.verdict(of: "firstOrderIsTaken") == .violated)
    let row = try #require(table.row("firstOrderIsTaken"))
    #expect(row.replay == .notFound(statesSearched: row.replay?.statesSearched ?? -1))
    #expect(row.decided == .full)
    #expect(row.verdict == .held)
    #expect(table.mismatches.isEmpty)
}
