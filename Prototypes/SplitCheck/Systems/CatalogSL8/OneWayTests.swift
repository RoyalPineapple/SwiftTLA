import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SL8. Fixed product must: report held; never a finding.

@Test func sl8Full() async throws {
    let report = await observe("SL8 full", { try await #check(Waiter.self) })
    #expect(report?.outcome == .held)
}

@Test func sl8HolderSide() async throws {
    let report = await observe("SL8 holder", { try await #check(WaiterWithResponderStandIn.self) })
    #expect(report?.claims["eventuallySent"]?.rawValue == "violated")
}

@Test func sl8MemberSide() async throws {
    let report = await observe("SL8 member", { try await #check(ResponderHarness.self) })
    #expect(report?.outcome == .held)
}
