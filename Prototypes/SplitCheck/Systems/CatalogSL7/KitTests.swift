import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SL7 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdictsWeak() async throws {
    let holder = try #require(await PieceCheck.quietly("HubWithReceiverStandIn") { try await #check(HubWithReceiverStandIn.self) })
    let member = await PieceCheck.quietly("ReceiverHarness") { try await #check(ReceiverHarness.self) }
    let split = SplitCheck(
        system: "CatalogSL7 (weak)", holder: holder, holderStart: try HubWithReceiverStandIn.Machine.initialMachines(),
        member: member, memberStart: try ReceiverHarness.Machine.initialMachines(),
        standInStart: try ReceiverStandIn.Machine.initialMachines(), fullStart: try Hub.Machine.initialMachines(),
        memberName: "Receiver", role: "receiver",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Hub") { try await #check(Hub.self) } }
    print("KITTABLE CatalogSL7 (weak)\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}

@Test func kitVerdictsStrong() async throws {
    let holder = try #require(await PieceCheck.quietly("StrongHubWithReceiverStandIn") { try await #check(StrongHubWithReceiverStandIn.self) })
    let member = await PieceCheck.quietly("ReceiverHarness") { try await #check(ReceiverHarness.self) }
    let split = SplitCheck(
        system: "CatalogSL7 (strong)", holder: holder, holderStart: try StrongHubWithReceiverStandIn.Machine.initialMachines(),
        member: member, memberStart: try ReceiverHarness.Machine.initialMachines(),
        standInStart: try ReceiverStandIn.Machine.initialMachines(), fullStart: try StrongHub.Machine.initialMachines(),
        memberName: "Receiver", role: "receiver",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("StrongHub") { try await #check(StrongHub.self) } }
    print("KITTABLE CatalogSL7 (strong)\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
