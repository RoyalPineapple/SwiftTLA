import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// attack630 A3, first form: the tally has no outputs (no outbox); the harness still holds it linked. The planted
/// harness sends `add` only once: P3 fails per environment state, and `tally.atMostOne` goes to the full check.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("AdderWithTallyStandIn") { try await #check(AdderWithTallyStandIn.self) })
    let member = await PieceCheck.quietly("TallyHarness") { try await #check(TallyHarness.self) }
    let split = SplitCheck(
        system: "AttackEnvGuard", holder: holder, holderStart: try AdderWithTallyStandIn.Machine.initialMachines(),
        member: member, memberStart: try TallyHarness.Machine.initialMachines(),
        standInStart: try TallyStandIn.Machine.initialMachines(), fullStart: try Adder.Machine.initialMachines(),
        memberName: "Tally", role: "tally",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Adder") { try await #check(Adder.self) } }
    print("KITTABLE AttackEnvGuard\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
    #expect(table.premises.first { $0.name == .environmentCoversHolder }?.held == false)
}
