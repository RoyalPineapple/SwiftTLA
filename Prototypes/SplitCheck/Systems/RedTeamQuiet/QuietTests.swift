import SwiftTLA
import SwiftTLATesting
import Testing

// Not broken. A linked member takes a message between two of its process steps: it does not wait to be quiet. So the
// stand-in, whose worker can always run, still takes the ping. Full: neverHearsPong violated. Caller side: violated
// (a real finding, which replay confirms). Echo side: NoUnacceptedMessage, since the harness may never take the
// echo's output (R14); the kit's sweep of it holds NoQueueOverfill.

@Test func quietFullCheck() async throws {
    let report = try await #check(Caller.self, failing: \.neverHearsPong)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.claims["neverHearsPong"]?.rawValue == "violated")
}

@Test func quietCallerSide() async throws {
    let report = try await #check(CallerWithEchoStandIn.self, failing: \.neverHearsPong)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.claims["neverHearsPong"]?.rawValue == "violated")
}

@Test func quietEchoSide() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("the harness never has to take the echo's output (R14), so a ping waits behind a full outbox") {
        found = try await #check(EchoHarness.self)
    }
    let report = try #require(found)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}
