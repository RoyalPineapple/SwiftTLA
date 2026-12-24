import SplitCheckKit
import SplitShared
import SwiftTLA
import SwiftTLATesting
import Testing

/// The counter bags by the last item ordered: the deli's side finds rightSandwich failing, replay finds the same run
/// in the full system, and the full check agrees.
@Test func staleCounterFindingReplaysInFullSystem() async throws {
    let holder = try await PieceCheck.run("DeliWithKitchenStandIn") {
        try await #check(DeliWithKitchenStandIn.self, failing: \.rightSandwich)
    }
    let member = try await PieceCheck.run("KitchenHarness") { try await #check(KitchenHarness.self) }
    let split = SplitCheck(holder: holder, holderStart: try DeliWithKitchenStandIn.Machine.initialMachines(),
                           member: member, memberStart: try KitchenHarness.Machine.initialMachines(),
                           fullStart: try Deli.Machine.initialMachines(), memberName: "Kitchen")
    let table = try await split.verdicts(compareWithFull: true) {
        try await PieceCheck.run("Deli") { try await #check(Deli.self, failing: \.rightSandwich) }
    }
    print("TABLE SmallDeliStaleCounter\n\(table.markdown)\nENDTABLE")
    let row = try #require(table.row("rightSandwich"))
    #expect(row.decided == .replayed)
    #expect(row.verdict == .violated)
    #expect(row.fullVerdict == .violated)
    if case .found(let run, _) = row.replay {
        print("REPLAYED RUN")
        for step in run { print("  \(step.action ?? "start"): \(step.fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " · "))") }
    } else {
        Issue.record("expected a replayed run, got \(String(describing: row.replay))")
    }
    #expect(table.mismatches.isEmpty)
    // The kit's own breadth-first search finds a counterexample as short as the report's.
    let own = try shortestCounterexample(to: "rightSandwich", from: DeliWithKitchenStandIn.Machine.initialMachines())
    #expect(own != nil && own?.count == holder.counterexample(for: "rightSandwich")?.count)
}
