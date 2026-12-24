import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// ThermostatHoldsCancelEarly through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ were written by the old rules (DESIGN.md, "What the prototype code does today").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("ThermostatWithFurnaceStandIn") { try await #check(ThermostatWithFurnaceStandIn.self) })
    let member = await PieceCheck.quietly("FurnaceHarness") { try await #check(FurnaceHarness.self) }
    let split = SplitCheck(
        system: "ThermostatHoldsCancelEarly", holder: holder, holderStart: try ThermostatWithFurnaceStandIn.Machine.initialMachines(),
        member: member, memberStart: try FurnaceHarness.Machine.initialMachines(),
        standInStart: try FurnaceStandIn.Machine.initialMachines(), fullStart: try Thermostat.Machine.initialMachines(),
        memberName: "Furnace", role: "furnace",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()))
    let table = try await split.verdicts { await PieceCheck.quietly("Thermostat") { try await #check(Thermostat.self) } }
    print("KITTABLE ThermostatHoldsCancelEarly\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
