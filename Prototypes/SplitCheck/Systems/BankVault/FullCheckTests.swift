import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// The correct system: every claim holds, in full and on both sides of the wall.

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
    let report = try await #check(TellerWithVaultStandIn.self)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .held)
}

// Vault's side.
@Test func vaultSide() async throws {
    let start = Date()
    let report = try await #check(VaultHarness.self)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
