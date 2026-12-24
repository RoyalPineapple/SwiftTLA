import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SS5. Fixed product must: report held (via the full check); never a finding because the visible run replays.

@Test func ss5Full() async throws {
    let report = await observe("SS5 full", { try await #check(Shop.self) })
    #expect(report?.outcome == .held)
}

@Test func ss5HolderSide() async throws {
    let report = await observe("SS5 holder", { try await #check(ShopWithStoreStandIn.self) })
    #expect(report?.claims["sentTwiceTakenOnce"]?.rawValue == "violated")
}

@Test func ss5MemberSide() async throws {
    let report = await observe("SS5 member", { try await #check(StoreHarness.self) })
    #expect(report?.outcome == .held)
}

/// The kit's replay must not find the holder side's finding in the full system: the full run has to break the claim
/// on real states, and `heardTaken` is a shared field.
@Test func ss5Replay() async throws {
    let start = try ShopWithStoreStandIn.Machine.initialMachines()
    let full = try Shop.Machine.initialMachines()
    guard let trace = try shortestCounterexample(to: "sentTwiceTakenOnce", from: start)?.map(\.fields) else {
        Issue.record("no counterexample on the holder side")
        return
    }
    let projection = Projection.shared(piece: try start[0].fields, full: try full[0].fields,
                                       renaming: standInRenaming(member: "Store"))
    let result = try replay(trace, projectedOnto: projection, in: full, goal: .breaks("sentTwiceTakenOnce"))
    print("SUMMARY SS5 replay \(result) projection=\(projection.names.sorted())")
    if case .notFound = result {} else { Issue.record("replay should not find the run: \(result)") }
    // Without the claim the projected run (minus heardTaken) is still what the catalog calls the visible run.
    let visible = Projection(names: projection.names.filter { !$0.hasSuffix("heardTaken") })
    let visibleResult = try replay(trace, projectedOnto: visible, in: full, goal: .visibleRunOnly)
    print("SUMMARY SS5 visible-run replay \(visibleResult)")
}
