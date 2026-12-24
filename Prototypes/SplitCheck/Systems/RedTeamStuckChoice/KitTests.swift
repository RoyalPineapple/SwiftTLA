import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// RedTeamStuckChoice through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("AppWithLoggerStandIn") { try await #check(AppWithLoggerStandIn.self) })
    let member = await PieceCheck.quietly("LoggerHarness") { try await #check(LoggerHarness.self) }
    let split = SplitCheck(
        system: "RedTeamStuckChoice", holder: holder, holderStart: try AppWithLoggerStandIn.Machine.initialMachines(),
        member: member, memberStart: try LoggerHarness.Machine.initialMachines(),
        standInStart: try LoggerStandIn.Machine.initialMachines(), fullStart: try App.Machine.initialMachines(),
        memberName: "Logger", role: "logger",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Logger"))
    let table = try await split.verdicts { await PieceCheck.quietly("App") { try await #check(App.self) } }
    print("KITTABLE RedTeamStuckChoice\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
