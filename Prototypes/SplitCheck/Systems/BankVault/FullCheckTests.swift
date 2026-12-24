import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// The correct system: every claim holds in full. Teller's side: the stand-in's vault steps are unfair (R4), so
// everyCustomerLeaves fails there (eventually claims go to the full check). Vault's side: NoUnacceptedMessage (below).

// Full.
@Test func fullCheck() async throws {
    let start = Date()
    let report = try await #check(Teller.self)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

// Teller's side.
@Test func tellerSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(everyCustomerLeaves)", isIntermittent: true) {
        found = try await #check(TellerWithVaultStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.claims["everyCustomerLeaves"]?.rawValue == "violated")
}

// Vault's side.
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
