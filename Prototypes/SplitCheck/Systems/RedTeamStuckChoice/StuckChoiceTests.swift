import SwiftTLA
import SwiftTLATesting
import Testing

// Unsound (liveness). Full: twoTicks violated (the beat never runs). App side: held (the stand-in's beat is fair and
// always enabled; no `#when` was removed, so no liveness fallback was recorded). Logger side: held.

@Test func stuckChoiceFullCheck() async throws {
    let report = try await #check(App.self, failing: \.twoTicks)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.claims["twoTicks"]?.rawValue == "violated")
}

@Test func stuckChoiceAppSide() async throws {
    let report = try await #check(AppWithLoggerStandIn.self)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.outcome == .held)
    #expect(report.claims["twoTicks"]?.rawValue == "held")
}

@Test func stuckChoiceLoggerSide() async throws {
    let report = try await #check(LoggerHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
