import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// attack630 A5: the planted holder copy holds 1 message each way where the sender holds 2. P0 compares the copy
/// with the sender token for token: it fails, and `atMostThreeUnanswered` goes to the full check (violated).
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("SenderWithEcho2StandIn") { try await #check(SenderWithEcho2StandIn.self) })
    let member = await PieceCheck.quietly("Echo2Harness") { try await #check(Echo2Harness.self) }
    let split = SplitCheck(
        system: "AttackRoomCopy", holder: holder, holderStart: try SenderWithEcho2StandIn.Machine.initialMachines(),
        member: member, memberStart: try Echo2Harness.Machine.initialMachines(),
        standInStart: try Echo2StandIn.Machine.initialMachines(), fullStart: try Sender.Machine.initialMachines(),
        memberName: "Echo2", role: "echo",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Sender") { try await #check(Sender.self) } }
    print("KITTABLE AttackRoomCopy\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
    #expect(table.premises.first { $0.name == .piecesAreTheSystems }?.held == false)
}
