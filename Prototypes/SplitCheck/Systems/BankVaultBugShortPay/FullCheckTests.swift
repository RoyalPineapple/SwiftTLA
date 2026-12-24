import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the vault (M): asked for thirty with no ten left, it pays a single twenty and says `paid(.twenty)`.
// The vault's own claims still hold; only the teller's rightAmount notices, through the vault's output.
// Must be found: rightAmount fails in full and on the teller's side (the stand-in keeps the wrong payload).

// Full: the short payment reaches the counter.
@Test func fullCheck() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(rightAmount)", isIntermittent: true) {
        found = try await #check(Teller.self)
    }
    let report = try #require(found)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .violated("rightAmount"))
}

// Teller's side: the stand-in keeps `amount: .twenty`.
@Test func tellerSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(rightAmount)", isIntermittent: true) {
        found = try await #check(TellerWithVaultStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .violated("rightAmount"))
}

// Vault's side: notesNeverNegative and everySlipIsAnswered still hold.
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
