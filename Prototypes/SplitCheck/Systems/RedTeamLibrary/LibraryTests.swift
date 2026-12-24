import SwiftTLA
import SwiftTLATesting
import Testing

// Library findings, each pinned to what the checker does today.

@Test func unreachedReachable() async throws {
    let report = try await #check(NeverTrue.self)
    print("NEVERTRUE\n\(report)\nENDNEVERTRUE")
    #expect(report.outcome == .held)
    #expect(report.claims["flagCanBeSet"]?.rawValue == "notReached")
}

@Test func innerDoorFull() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("a message waiting for room in the receiver's own linked door is reported as unaccepted") {
        found = try await #check(DoorFullSource.self)
    }
    let report = try #require(found)
    print("DOORFULL\n\(report)\nENDDOORFULL")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}

@Test func outboxFull() async throws {
    let report = try await #check(OutboxFullSource.self)
    print("OUTBOXFULL\n\(report)\nENDOUTBOXFULL")
    #expect(report.outcome == .held)
}
