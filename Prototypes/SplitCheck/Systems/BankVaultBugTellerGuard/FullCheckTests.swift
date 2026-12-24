import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the teller (H): `ask` lets a customer whose cash is still on the counter ask again.
// Must be found: waitingOrServed fails in full and on the teller's side (a real run, so the replay finds it).

// Full: the teller's own bug.
@Test func fullCheck() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(waitingOrServed)", isIntermittent: true) {
        found = try await #check(Teller.self)
    }
    let report = try #require(found)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .violated("waitingOrServed"))
}

// Teller's side: the same run, with the stand-in.
@Test func tellerSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(waitingOrServed)", isIntermittent: true) {
        found = try await #check(TellerWithVaultStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .violated("waitingOrServed"))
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
