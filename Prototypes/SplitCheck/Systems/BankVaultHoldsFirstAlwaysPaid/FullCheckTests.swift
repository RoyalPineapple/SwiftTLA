import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Must hold: the teller claims the first answer is always `paid` (true of the real vault, which starts full).
// The claim depends on the vault's private notes, which the stand-in drops: the teller's side finds a run
// that the real system does not have. The replay must fail and the claim must be checked in full (held).

// Full: the first slip the vault answers always finds its notes.
@Test func fullCheck() async throws {
    let start = Date()
    let report = try await #check(Teller.self)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

// Teller's side: spurious, the stand-in may refuse the first slip.
@Test func tellerSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(firstAnswerIsPaid)", isIntermittent: true) {
        found = try await #check(TellerWithVaultStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .violated("firstAnswerIsPaid"))
}

// Vault's side: the vault is unchanged.
@Test func vaultSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)", isIntermittent: true) {
        found = try await #check(VaultHarness.self)
    }
    let report = try #require(found)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}
