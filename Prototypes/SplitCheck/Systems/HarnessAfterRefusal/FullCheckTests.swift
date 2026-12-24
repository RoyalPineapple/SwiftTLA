import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Not golden output. DESIGN.md's harness with one more action, `afterRefusal()`, so that setting a refused message
// aside is not a stop. Compare with the M side of ParkingLot, LibraryDesk and Thermostat, which stop.

// ParkingLot's lot.
@Test func lotSide() async throws {
    let start = Date()
    let report = try await #check(LotControllerHarnessAfterRefusal.self)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}

// LibraryDesk's catalogue.
@Test func catalogueSide() async throws {
    let start = Date()
    let report = try await #check(CatalogueHarnessAfterRefusal.self)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}

// Thermostat's furnace.
@Test func furnaceSide() async throws {
    let start = Date()
    let report = try await #check(FurnaceHarnessAfterRefusal.self)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}

// ThermostatBugEagerVent's furnace: the bug is missed (the owned furnace's warm-up blocks the harness's inputs).
@Test func ventingFurnaceSide() async throws {
    let start = Date()
    let report = try await #check(VentingFurnaceHarnessAfterRefusal.self)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
