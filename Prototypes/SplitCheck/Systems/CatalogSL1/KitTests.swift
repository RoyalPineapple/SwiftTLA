import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SL1 through the split kit: every claim's verdict, where it was decided, and the full check's verdict
/// beside it (CATALOG-STATUS.md). The test fails on a mismatch.
@Test func kitVerdicts() async throws {
    let holder = try #require(await PieceCheck.quietly("StarterWithPeerStandIn") { try await #check(StarterWithPeerStandIn.self) })
    let member = await PieceCheck.quietly("PeerHarness") { try await #check(PeerHarness.self) }
    let split = SplitCheck(
        system: "CatalogSL1", holder: holder, holderStart: try StarterWithPeerStandIn.Machine.initialMachines(),
        member: member, memberStart: try PeerHarness.Machine.initialMachines(),
        standInStart: try PeerStandIn.Machine.initialMachines(), fullStart: try Starter.Machine.initialMachines(),
        memberName: "Peer", role: "peer",
        sourceDirectory: URL(fileURLWithPath: #filePath).deletingLastPathComponent())
    let table = try await split.verdicts { await PieceCheck.quietly("Starter") { try await #check(Starter.self) } }
    print("KITTABLE CatalogSL1\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
