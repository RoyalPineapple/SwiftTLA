import SwiftTLA
import SwiftTLATesting
import Testing

// Full: twoTicks violated (the beat never runs). App side: violated too: the stand-in's beat lost a choice over
// dropped state, so R4 makes it `@Unfair`, and nothing forces it to run. (Under the old rules it was fair, and the app
// side held: unsound.) Eventually claims go to the full check anyway. Logger side: held.

@Test func stuckChoiceFullCheck() async throws {
    let report = try await #check(App.self, failing: \.twoTicks)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.claims["twoTicks"]?.rawValue == "violated")
}

@Test func stuckChoiceAppSide() async throws {
    let report = try await #check(AppWithLoggerStandIn.self, failing: \.twoTicks)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.claims["twoTicks"]?.rawValue == "violated")
}

@Test func stuckChoiceLoggerSide() async throws {
    let report = try await #check(LoggerHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
