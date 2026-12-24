import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// attack630 A2: the planted stand-in may say hi twice for one ping. The holder side runs it linked, where a step
/// needs room per outcome; its finding is replayed on the full system.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("SenderWithEcho2StandIn") { try await #check(SenderWithEcho2StandIn.self) })
    let member = await PieceCheck.quietly("Echo2Harness") { try await #check(Echo2Harness.self) }
    let split = SplitCheck(
        system: "AttackRoom", holder: holder, holderStart: try SenderWithEcho2StandIn.Machine.initialMachines(),
        member: member, memberStart: try Echo2Harness.Machine.initialMachines(),
        standInStart: try Echo2StandIn.Machine.initialMachines(), fullStart: try Sender.Machine.initialMachines(),
        memberName: "Echo2", role: "echo",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Sender") { try await #check(Sender.self) } }
    print("KITTABLE AttackRoom\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
