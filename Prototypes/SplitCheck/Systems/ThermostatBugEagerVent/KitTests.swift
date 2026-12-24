import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// ThermostatBugEagerVent through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("ThermostatWithFurnaceStandIn") { try await #check(ThermostatWithFurnaceStandIn.self) })
    let member = await PieceCheck.quietly("FurnaceHarness") { try await #check(FurnaceHarness.self) }
    let split = SplitCheck(
        system: "ThermostatBugEagerVent", holder: holder, holderStart: try ThermostatWithFurnaceStandIn.Machine.initialMachines(),
        member: member, memberStart: try FurnaceHarness.Machine.initialMachines(),
        standInStart: try FurnaceStandIn.Machine.initialMachines(), fullStart: try Thermostat.Machine.initialMachines(),
        memberName: "Furnace", role: "furnace",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Furnace"),
        // The planted bug makes warmth fall without bound, so no exhaustive search finishes: the kit's searches stop
        // at these limits and say so (P1 and P3 fail at the limit; the sweeps are incomplete).
        replayLimit: 200_000, premiseLimit: 200_000)
    let table = try await split.verdicts { await PieceCheck.quietly("Thermostat") { try await #check(Thermostat.self) } }
    print("KITTABLE ThermostatBugEagerVent\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
