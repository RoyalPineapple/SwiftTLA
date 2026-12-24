import SwiftTLA
import SwiftTLATesting
import Testing

// Split and full disagree, through a checker defect. Full: NoUnacceptedMessage violated: the second `note` waits while
// the spinner's door is full, and the checker calls that a refusal (see RedTeamLibrary, innerDoorFull). App side:
// held. Logger side: held.

@Test func nestedFullCheck() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated in full: a full inner door counted as a refusal") {
        found = try await #check(App.self)
    }
    let report = try #require(found)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}

@Test func nestedAppSide() async throws {
    let report = try await #check(AppWithLoggerStandIn.self)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.outcome == .held)
    #expect(report.claims["twoTicks"]?.rawValue == "held")
}

@Test func nestedLoggerSide() async throws {
    let report = try await #check(LoggerHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
