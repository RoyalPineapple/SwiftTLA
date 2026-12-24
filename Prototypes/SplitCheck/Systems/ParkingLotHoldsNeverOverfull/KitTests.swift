import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// ParkingLotHoldsNeverOverfull through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ were written by the old rules (DESIGN.md, "What the prototype code does today").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("EntryGateWithLotControllerStandIn") { try await #check(EntryGateWithLotControllerStandIn.self) })
    let member = await PieceCheck.quietly("LotControllerHarness") { try await #check(LotControllerHarness.self) }
    let split = SplitCheck(
        system: "ParkingLotHoldsNeverOverfull", holder: holder, holderStart: try EntryGateWithLotControllerStandIn.Machine.initialMachines(),
        member: member, memberStart: try LotControllerHarness.Machine.initialMachines(),
        standInStart: try LotControllerStandIn.Machine.initialMachines(), fullStart: try EntryGate.Machine.initialMachines(),
        memberName: "LotController", role: "lot",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()))
    let table = try await split.verdicts { await PieceCheck.quietly("EntryGate") { try await #check(EntryGate.self) } }
    print("KITTABLE ParkingLotHoldsNeverOverfull\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
