import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SL1. Fixed product must: report the finding EvA and the stop; never held.

@Test func sl1Full() async throws {
    let report = await observe("SL1 full", { try await #check(Starter.self) })
    #expect(report?.outcome == .stopped)
    #expect(report?.claims["eventuallySent"]?.rawValue == "undetermined")
}

@Test func sl1HolderSide() async throws {
    let report = await observe("SL1 holder", { try await #check(StarterWithPeerStandIn.self) })
    #expect(report?.claims["eventuallySent"]?.rawValue == "violated")
}

@Test func sl1MemberSide() async throws {
    let report = await observe("SL1 member", { try await #check(PeerHarness.self) })
    #expect(report?.claims["peer.eventuallySent"]?.rawValue == "violated")
}
