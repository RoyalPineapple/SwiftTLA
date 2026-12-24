import SwiftTLA
import SwiftTLATesting
import Testing

// Unsound (soundness step 3). Full: bell.announcedBeforeSecondPress violated: the linked bell takes the second press
// while its announce step waits for room in its outbox (and a linked member takes messages between process steps
// anyway). Bell side: violated too, now that the generated harness holds the bell `@Linked` (R5); with the old `@Owned`
// harness it was held (its outputs never waited, so announce always ran first). Ringer side: held.

@Test func outboxFullCheck() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated in full: the bell takes the second press before it announces") {
        found = try await #check(Ringer.self)
    }
    let report = try #require(found)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.claims["bell.announcedBeforeSecondPress"]?.rawValue == "violated")
}

@Test func outboxRingerSide() async throws {
    let report = try await #check(RingerWithBellStandIn.self)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.outcome == .held)
}

@Test func outboxBellSide() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated on the bell side: the linked bell takes the second press before it announces") {
        found = try await #check(BellHarness.self)
    }
    let report = try #require(found)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.claims["bell.announcedBeforeSecondPress"]?.rawValue == "violated")
}
