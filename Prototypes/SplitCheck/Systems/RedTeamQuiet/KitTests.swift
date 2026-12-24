import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamQuiet through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ were written by the old rules (DESIGN.md, "What the prototype code does today").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("CallerWithEchoStandIn") { try await #check(CallerWithEchoStandIn.self) })
    let member = await PieceCheck.quietly("EchoHarness") { try await #check(EchoHarness.self) }
    let split = SplitCheck(
        system: "RedTeamQuiet", holder: holder, holderStart: try CallerWithEchoStandIn.Machine.initialMachines(),
        member: member, memberStart: try EchoHarness.Machine.initialMachines(),
        standInStart: try EchoStandIn.Machine.initialMachines(), fullStart: try Caller.Machine.initialMachines(),
        memberName: "Echo", role: "echo",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()))
    let table = try await split.verdicts { await PieceCheck.quietly("Caller") { try await #check(Caller.self) } }
    print("KITTABLE RedTeamQuiet\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
