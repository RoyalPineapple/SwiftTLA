import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SS4. Fixed product must: report OnlyZero (here onlyFalse) violated.

@Test func ss4Full() async throws {
    let report = await observe("SS4 full", { try await #check(Reader.self) })
    #expect(report?.claims["onlyFalse"]?.rawValue == "violated")
}

@Test func ss4HolderSide() async throws {
    let report = await observe("SS4 holder", { try await #check(ReaderWithRegisterStandIn.self) })
    #expect(report?.claims["onlyFalse"]?.rawValue == "violated")
}

@Test func ss4MemberSide() async throws {
    let report = await observe("SS4 member", { try await #check(RegisterHarness.self) })
    #expect(report?.outcome == .held)
}

/// The holder side's finding, replayed on the full system by the kit.
@Test func ss4Replay() async throws {
    let start = try ReaderWithRegisterStandIn.Machine.initialMachines()
    let full = try Reader.Machine.initialMachines()
    guard let trace = try shortestCounterexample(to: "onlyFalse", from: start)?.map(\.fields) else {
        Issue.record("no counterexample on the holder side")
        return
    }
    let projection = Projection.shared(piece: try start[0].fields, full: try full[0].fields,
                                       renaming: standInRenaming(member: "Register"))
    let result = try replay(trace, projectedOnto: projection, in: full, goal: .breaks("onlyFalse"), maximumStates: 1_000_000)
    print("SUMMARY SS4 replay \(result) projection=\(projection.names.sorted())")
    if case .found = result {} else { Issue.record("replay did not find the run: \(result)") }
}
