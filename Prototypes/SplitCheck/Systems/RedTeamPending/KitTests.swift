import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamPending through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("SourceWithRelayStandIn") { try await #check(SourceWithRelayStandIn.self) })
    let member = await PieceCheck.quietly("RelayHarness") { try await #check(RelayHarness.self) }
    let split = SplitCheck(
        system: "RedTeamPending", holder: holder, holderStart: try SourceWithRelayStandIn.Machine.initialMachines(),
        member: member, memberStart: try RelayHarness.Machine.initialMachines(),
        standInStart: try RelayStandIn.Machine.initialMachines(), fullStart: try Source.Machine.initialMachines(),
        memberName: "Relay", role: "relay",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Relay"))
    let table = try await split.verdicts { await PieceCheck.quietly("Source") { try await #check(Source.self) } }
    print("KITTABLE RedTeamPending\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
