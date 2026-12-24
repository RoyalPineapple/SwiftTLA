import SwiftTLA
import SwiftTLATesting
import Testing

// Not broken: `pendingDeliveries` lists only the holder's own queues, not the relay's door to its sink.
// Relay side: the any-sender sends `forward` with no limit (the source stops at two, which the sink's door holds), so
// a third `forward` reaches the relay while its door to the sink is full, and the checker counts that as a refusal
// (the defect RedTeamLibrary's innerDoorFull shows; RedTeamNested meets it too). NoUnacceptedMessage is never decided
// by pieces.

@Test func pendingFullCheck() async throws {
    let report = try await #check(Source.self)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

@Test func pendingSourceSide() async throws {
    let report = try await #check(SourceWithRelayStandIn.self)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.outcome == .held)
}

@Test func pendingRelaySide() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated on the relay side: a full inner door counted as a refusal") {
        found = try await #check(RelayHarness.self)
    }
    let report = try #require(found)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}
