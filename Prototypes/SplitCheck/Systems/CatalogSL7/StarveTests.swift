import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SL7. Fixed product must: weak fairness: finding Ev1; strong fairness: held is allowed.

@Test func sl7FullWeak() async throws {
    let report = await observe("SL7 full weak", { try await #check(Hub.self) })
    #expect(report?.claims["first.eventuallyAcked"]?.rawValue == "violated")
}

@Test func sl7FullStrong() async throws {
    let report = await observe("SL7 full strong", { try await #check(StrongHub.self) })
    #expect(report?.claims["first.eventuallyAcked"]?.rawValue == "held")
}

@Test func sl7MemberSide() async throws {
    let report = await observe("SL7 member", { try await #check(ReceiverHarness.self) })
    #expect(report?.outcome == .held)
}
