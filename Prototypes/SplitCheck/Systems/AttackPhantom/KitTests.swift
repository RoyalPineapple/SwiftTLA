import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// attack630 A1: the planted stand-in turned the beeper's process step `hello` into an input. P1 classifies
/// steps by their kind in the machine, so the beeper's own `hello` step has no stand-in step that is not an input: P1
/// fails and `heardOnlyAfterCall` goes to the full check (violated).
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("HostWithBeeperStandIn") { try await #check(HostWithBeeperStandIn.self) })
    let member = await PieceCheck.quietly("BeeperHarness") { try await #check(BeeperHarness.self) }
    let split = SplitCheck(
        system: "AttackPhantom", holder: holder, holderStart: try HostWithBeeperStandIn.Machine.initialMachines(),
        member: member, memberStart: try BeeperHarness.Machine.initialMachines(),
        standInStart: try BeeperStandIn.Machine.initialMachines(), fullStart: try Host.Machine.initialMachines(),
        memberName: "Beeper", role: "beeper",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Host") { try await #check(Host.self) } }
    print("KITTABLE AttackPhantom\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
    #expect(table.premises.first { $0.name == .standInCoversMember }?.held == false)
}
