import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// BankVaultBugShortPay through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ were written by the old rules (DESIGN.md, "What the prototype code does today").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("TellerWithVaultStandIn") { try await #check(TellerWithVaultStandIn.self) })
    let member = await PieceCheck.quietly("VaultHarness") { try await #check(VaultHarness.self) }
    let split = SplitCheck(
        system: "BankVaultBugShortPay", holder: holder, holderStart: try TellerWithVaultStandIn.Machine.initialMachines(),
        member: member, memberStart: try VaultHarness.Machine.initialMachines(),
        standInStart: try VaultStandIn.Machine.initialMachines(), fullStart: try Teller.Machine.initialMachines(),
        memberName: "Vault", role: "vault",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()))
    let table = try await split.verdicts { await PieceCheck.quietly("Teller") { try await #check(Teller.self) } }
    print("KITTABLE BankVaultBugShortPay\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
