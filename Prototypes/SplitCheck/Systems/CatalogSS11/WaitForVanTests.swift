import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SS11. Fixed product must: find the refusal (NoUnacceptedMessage), never judge it by pieces.

@Test func ss11Full() async throws {
    let report = await observe("SS11 full", { try await #check(Counter.self) })
    #expect(report?.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}

@Test func ss11HolderSide() async throws {
    let report = await observe("SS11 holder", { try await #check(CounterWithKitchenStandIn.self) })
    #expect(report?.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}

@Test func ss11MemberSide() async throws {
    let report = await observe("SS11 member", { try await #check(KitchenHarness.self) })
    #expect(report?.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}
