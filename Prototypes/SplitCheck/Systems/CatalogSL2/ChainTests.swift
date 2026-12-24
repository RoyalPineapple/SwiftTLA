import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SL2. Fixed product must: ClaimA (bothLeft) not held: a finding.

@Test func sl2Full() async throws {
    let report = await observe("SL2 full", { try await #check(Source.self) })
    #expect(report?.claims["middle.NoUnacceptedMessage"]?.rawValue == "violated")
    #expect(report?.claims["bothLeft"]?.rawValue == "undetermined")
}

@Test func sl2HolderSide() async throws {
    let report = await observe("SL2 holder", { try await #check(SourceWithMiddleStandIn.self) })
    #expect(report?.claims["bothLeft"]?.rawValue == "held")
}

@Test func sl2MemberSide() async throws {
    let report = await observe("SL2 member", { try await #check(MiddleHarness.self) })
    #expect(report?.claims["middle.NoUnacceptedMessage"]?.rawValue == "violated")
}
