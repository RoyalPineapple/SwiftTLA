import SwiftTLA
import SwiftTLATesting
import Testing

// Full: neverLit held. Room side: held: `look()` returns `wired`, so R2 keeps it and the stand-in's branch is the real
// one. (Under the old rules the stand-in chose freely, the room side found a false run, and replay had to reject it;
// RedTeamProcessChoice now covers that.) Lamp side: held.

@Test func processBranchFullCheck() async throws {
    let report = try await #check(Room.self)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

@Test func processBranchRoomSide() async throws {
    let report = try await #check(RoomWithLampStandIn.self)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.outcome == .held)
}

@Test func processBranchLampSide() async throws {
    let report = try await #check(LampHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
