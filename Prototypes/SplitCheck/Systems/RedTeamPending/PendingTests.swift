import SwiftTLA
import SwiftTLATesting
import Testing

// Not broken: `pendingDeliveries` lists only the holder's own queues, not the relay's door to its sink.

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
    let report = try await #check(RelayHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
