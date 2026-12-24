import SplitCheckKit
import SplitShared
import SwiftTLA
import SwiftTLATesting
import Testing

/// The small deli split at its kitchen wall: every claim the split decides has the full check's verdict.
///
/// The deli's side finds everyBuzzerComesBack failing: the stand-in may refuse every order forever, which the real
/// kitchen, restocked by the van, does not. A behaviour claim is not replayed, so it is checked in full, and holds.
@Test func splitVerdictsMatchFullCheck() async throws {
    let holder = try await PieceCheck.run("DeliWithKitchenStandIn") {
        try await #check(DeliWithKitchenStandIn.self, failing: \.everyBuzzerComesBack)
    }
    let member = try await PieceCheck.run("KitchenHarness") { try await #check(KitchenHarness.self) }
    let split = SplitCheck(holder: holder, holderStart: try DeliWithKitchenStandIn.Machine.initialMachines(),
                           member: member, memberStart: try KitchenHarness.Machine.initialMachines(),
                           fullStart: try Deli.Machine.initialMachines(), memberName: "Kitchen")
    let table = try await split.verdicts(compareWithFull: true) {
        try await PieceCheck.run("Deli") { try await #check(Deli.self) }
    }
    print("TABLE SmallDeli\n\(table.markdown)\nENDTABLE")
    #expect(table.mismatches.isEmpty)
    #expect(table.rows.allSatisfy { $0.decided != .replayed && $0.decided != .notDecided })
    #expect(table.row("everyBuzzerComesBack")?.decided == .full)
    #expect(table.row("everyBuzzerComesBack")?.verdict == .held)
}

/// What the pieces and the full system call their fields, and which ones replay compares.
@Test func projectionKeepsTheSharedFields() throws {
    let holder = try DeliWithKitchenStandIn.Machine.initialMachines()[0].fields
    let member = try KitchenHarness.Machine.initialMachines()[0].fields
    let full = try Deli.Machine.initialMachines()[0].fields
    for (name, fields) in [("holder", holder), ("member", member), ("full", full)] {
        print("FIELDS \(name)")
        for key in fields.keys.sorted() { print("  \(key) = \(fields[key]!)") }
    }
    let renaming = standInRenaming(member: "Kitchen")
    let holderSide = Projection.shared(piece: holder, full: full, renaming: renaming)
    let memberSide = Projection.shared(piece: member, full: full, renaming: renaming)
    print("PROJECTION holder \(holderSide.names.sorted())\nPROJECTION member \(memberSide.names.sorted())")
    // The starting states agree on every shared field once the stand-in's type names are undone.
    #expect(holderSide.piece(holder) == holderSide.full(full))
    #expect(memberSide.piece(member) == memberSide.full(full))
    #expect(holderSide.names == ["counter.rack", "counter.toGoWindow", "kitchen.grill", "kitchen.rail",
                                 "kitchen.inputs waiting", "kitchen.outputs waiting"])
    #expect(memberSide.names == ["kitchen.grill", "kitchen.rail", "kitchen.onHand", "kitchen.vanCalled",
                                 "kitchen.van.called", "kitchen.van.stopsMade", "kitchen.van.inputs waiting",
                                 "kitchen.van.outputs waiting"])
}

/// Replay finds the full system's own run to a reachable state, and says not found for one it cannot reach.
@Test func replayFindsOnlyRealRuns() throws {
    let full = try Deli.Machine.initialMachines()
    let projection = Projection(names: ["counter.rack"])
    let real = try replay([["counter.rack": "[one, two, three]"], ["counter.rack": "[two, three]"],
                           ["counter.rack": "[three]"]], projectedOnto: projection, in: full)
    guard case .found(let run, _) = real else {
        Issue.record("expected a run, got \(real)")
        return
    }
    #expect(run.last?.fields["counter.self.rack"] == "[three]")
    let impossible = try replay([["counter.rack": "[one, two, three]"], ["counter.rack": "[three, two, one]"]],
                                projectedOnto: projection, in: full)
    #expect(impossible == .notFound(statesSearched: impossible.statesSearched))
}
