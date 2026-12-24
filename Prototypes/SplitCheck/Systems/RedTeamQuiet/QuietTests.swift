import SwiftTLA
import SwiftTLATesting
import Testing

// Not broken. A linked member takes a message between two of its process steps: it does not wait to be quiet. So the
// stand-in, whose worker can always run, still takes the ping. Full: neverHearsPong violated. Caller side: violated
// (a real finding, which replay confirms). Echo side: held.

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
    let report = try await #check(EchoHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
