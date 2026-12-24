import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SL9. Fixed product must: held or fallback, never a finding.

@Test func sl9Full() async throws {
    let report = await observe("SL9 full", { try await #check(Counter.self) })
    #expect(report?.outcome == .held)
}

@Test func sl9HolderSide() async throws {
    let report = await observe("SL9 holder", { try await #check(CounterWithKitchenStandIn.self) })
    #expect(report?.claims["everyOrderAnswered"]?.rawValue == "held")
}

@Test func sl9MemberSide() async throws {
    let report = await observe("SL9 member", { try await #check(KitchenHarness.self) })
    #expect(report?.outcome == .held)
}
