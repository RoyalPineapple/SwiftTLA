import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SL3. Fixed product must: report the finding (InputLeadsToIdle violated); never held.

@Test func sl3Full() async throws {
    let report = await observe("SL3 full", { try await #check(Pinger.self) })
    #expect(report?.claims["inputLeadsToIdle"]?.rawValue == "violated")
}

@Test func sl3HolderSide() async throws {
    let report = await observe("SL3 holder", { try await #check(PingerWithPongerStandIn.self) })
    #expect(report?.claims["inputLeadsToIdle"]?.rawValue == "violated")
}

@Test func sl3MemberSide() async throws {
    let report = await observe("SL3 member", { try await #check(PongerHarness.self) })
    #expect(report?.outcome == .held)
}
