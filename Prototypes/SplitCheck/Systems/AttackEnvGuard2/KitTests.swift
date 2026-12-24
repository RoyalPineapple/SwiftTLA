import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// attack630 A3: the planted harness sends `add` only once. P3 compares per environment state, so the holder's
/// second `add` has no environment step: P3 fails and `tally.atMostOne` goes to the full check (violated).
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("Adder2WithTally2StandIn") { try await #check(Adder2WithTally2StandIn.self) })
    let member = await PieceCheck.quietly("Tally2Harness") { try await #check(Tally2Harness.self) }
    let split = SplitCheck(
        system: "AttackEnvGuard2", holder: holder, holderStart: try Adder2WithTally2StandIn.Machine.initialMachines(),
        member: member, memberStart: try Tally2Harness.Machine.initialMachines(),
        standInStart: try Tally2StandIn.Machine.initialMachines(), fullStart: try Adder2.Machine.initialMachines(),
        memberName: "Tally2", role: "tally",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Adder2") { try await #check(Adder2.self) } }
    print("KITTABLE AttackEnvGuard2\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
    #expect(table.premises.first { $0.name == .environmentCoversHolder }?.held == false)
}
