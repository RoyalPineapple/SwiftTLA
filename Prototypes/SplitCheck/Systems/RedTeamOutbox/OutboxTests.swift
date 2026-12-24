import SwiftTLA
import SwiftTLATesting
import Testing

// Unsound (soundness step 3). Full: bell.announcedBeforeSecondPress violated: the linked bell takes the second press
// while its announce step waits for room in its outbox (and a linked member takes messages between process steps
// anyway). Bell side: held: the harness delivers only when it is quiet, and the owned bell's outputs never wait, so
// announce always runs first. Ringer side: held.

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
    let report = try await #check(BellHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
    #expect(report.claims["bell.announcedBeforeSecondPress"]?.rawValue == "held")
}
