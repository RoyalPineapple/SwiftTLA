import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// attack630 A2, second form: as AttackRoom, with a freed process step that may say hi on its own (unfair).
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("SenderWithEcho3StandIn") { try await #check(SenderWithEcho3StandIn.self) })
    let member = await PieceCheck.quietly("Echo3Harness") { try await #check(Echo3Harness.self) }
    let split = SplitCheck(
        system: "AttackRoom2", holder: holder, holderStart: try SenderWithEcho3StandIn.Machine.initialMachines(),
        member: member, memberStart: try Echo3Harness.Machine.initialMachines(),
        standInStart: try Echo3StandIn.Machine.initialMachines(), fullStart: try Sender3.Machine.initialMachines(),
        memberName: "Echo3", role: "echo",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(),
        // The stand-in's freed `chirp` may say hi without end, so the holder side is unbounded: limits.
        replayLimit: 20_000, premiseLimit: 20_000)
    let table = try await split.verdicts { await PieceCheck.quietly("Sender3") { try await #check(Sender3.self) } }
    print("KITTABLE AttackRoom2\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
