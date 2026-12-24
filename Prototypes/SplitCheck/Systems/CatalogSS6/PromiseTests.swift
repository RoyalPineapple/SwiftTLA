import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SS6. Fixed product must: report AnswersMatch held; never report the derived promise as a finding.

@Test func ss6Full() async throws {
    let report = await observe("SS6 full", { try await #check(RetryingClient.self) })
    #expect(report?.outcome == .held)
}

@Test func ss6HolderSide() async throws {
    let report = await observe("SS6 holder", { try await #check(RetryingClientWithServerStandIn.self) })
    // The broken derived promise ends the search, so answersMatch is undetermined in the same check.
    #expect(report?.claims["answersMatch"]?.rawValue == "undetermined")
    #expect(report?.claims["server.derivedPromise"]?.rawValue == "violated")
}

/// The holder's own claim checked apart from the derived promise.
@Test func ss6HolderSideOwnClaim() async throws {
    let report = await observe("SS6 holder answersMatch only", {
        try await #check(RetryingClientWithServerStandIn.self, claims: \.answersMatch)
    })
    #expect(report?.claims["answersMatch"]?.rawValue == "held")
}

@Test func ss6MemberSide() async throws {
    let report = await observe("SS6 member", { try await #check(ServerHarness.self) })
    #expect(report?.outcome == .held)
}
