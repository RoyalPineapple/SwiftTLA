import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// BankVaultHoldsFirstAlwaysPaid through the split kit: every claim's verdict, where it was decided, and the full check's verdict beside
/// it. The pieces in Split/ are split-gen's output (DESIGN.md, "Pieces of one wall").
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("TellerWithVaultStandIn") { try await #check(TellerWithVaultStandIn.self) })
    let member = await PieceCheck.quietly("VaultHarness") { try await #check(VaultHarness.self) }
    let split = SplitCheck(
        system: "BankVaultHoldsFirstAlwaysPaid", holder: holder, holderStart: try TellerWithVaultStandIn.Machine.initialMachines(),
        member: member, memberStart: try VaultHarness.Machine.initialMachines(),
        standInStart: try VaultStandIn.Machine.initialMachines(), fullStart: try Teller.Machine.initialMachines(),
        memberName: "Vault", role: "vault",
        claimsReadingTheWall: try claimsReadingIdleOrPending(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent()),
        droppedOutputs: try outputsTheHarnessDrops(inDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), member: "Vault"))
    let table = try await split.verdicts { await PieceCheck.quietly("Teller") { try await #check(Teller.self) } }
    print("KITTABLE BankVaultHoldsFirstAlwaysPaid\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
