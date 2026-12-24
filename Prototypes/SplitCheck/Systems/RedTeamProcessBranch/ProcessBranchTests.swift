import SwiftTLA
import SwiftTLATesting
import Testing

// A false finding that replay must catch. Full: neverLit held. Room side: neverLit violated (the stand-in's free
// choice lights the lamp); no full run has the same projected states, so the fallback checks it in full. Lamp side:
// held.

@Test func processBranchFullCheck() async throws {
    let report = try await #check(Room.self)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

@Test func processBranchRoomSide() async throws {
    let report = try await #check(RoomWithLampStandIn.self, failing: \.neverLit)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.claims["neverLit"]?.rawValue == "violated")
}

@Test func processBranchLampSide() async throws {
    let report = try await #check(LampHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
