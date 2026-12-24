import SplitCheckKit
import SplitShared
import SwiftTLA
import SwiftTLATesting
import Testing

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
    // The harness holds the kitchen `@Linked` (R5), so the kitchen's own queues are shared too.
    #expect(Set(memberSide.names) == ["kitchen.grill", "kitchen.rail", "kitchen.onHand", "kitchen.vanCalled",
                                      "kitchen.van.called", "kitchen.van.stopsMade", "kitchen.van.inputs waiting",
                                      "kitchen.van.outputs waiting", "kitchen.inputs waiting", "kitchen.outputs waiting"])
}

/// Replay finds the full system's own run to a reachable state, and says not found for one it cannot reach.
@Test func replayFindsOnlyRealRuns() throws {
    let full = try Deli.Machine.initialMachines()
    let projection = Projection(names: ["counter.rack"])
    let real = try replay([["counter.rack": "[one, two, three]"], ["counter.rack": "[two, three]"],
                           ["counter.rack": "[three]"]], projectedOnto: projection, in: full, goal: .visibleRunOnly)
    guard case .found(let run, _) = real else {
        Issue.record("expected a run, got \(real)")
        return
    }
    #expect(run.last?.fields["counter.self.rack"] == "[three]")
    let impossible = try replay([["counter.rack": "[one, two, three]"], ["counter.rack": "[three, two, one]"]],
                                projectedOnto: projection, in: full, goal: .visibleRunOnly)
    #expect(impossible == .notFound(statesSearched: impossible.statesSearched))
}

/// P1 fails for a stand-in that cannot do what the kitchen does: one that always says sorry (eighty-sixes every
/// order) never takes a slip, so every step where the real kitchen takes an order is uncovered. The any-sender harness's
/// graph is too large to walk here (RESULTS.md), so the real stand-in is walked to a limit: no edge uncovered by then.
@Test func standInThatAlwaysSaysSorryFailsP1() throws {
    let harness = try KitchenHarness.Machine.initialMachines()
    let good = try checkStandInCoversMember(harness: harness, standIn: KitchenStandIn.Machine.initialMachines(),
                                            role: "kitchen", renaming: standInRenaming(member: "Kitchen"),
                                            maximumStates: 20_000)
    let bad = try checkStandInCoversMember(harness: harness, standIn: KitchenSorryStandIn.Machine.initialMachines(),
                                           role: "kitchen", renaming: standInRenaming(member: "Kitchen") + [
                                               Projection.Renaming("KitchenSorryStandIn", to: "Kitchen")],
                                           maximumStates: 20_000)
    print("P1 good: \(good.summary)\nP1 sorry: \(bad.summary)")
    #expect(good.uncoveredEdges == 0)
    #expect(!bad.held)
    #expect(bad.uncoveredEdges > 0)
}
