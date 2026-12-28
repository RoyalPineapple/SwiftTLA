@testable import DoorClient
import RelayKit
import SwiftTLATesting
import Testing

@Test func bothIndependentTurnsReachAllFourStates() async throws {
    let report = try await #check(Door.self)
    #expect(report.outcome == .held)
    #expect(report.distinctStates == 4)
}

@Test func injectedReceiverKeepsItsCompletedTurn() throws {
    var bell = Bell()
    let ring = try #require(bell._turnList.first)
    let rang = bell._take(ring)
    try #require(rang && bell.rang)
    var door = Door(receiver: bell)
    let before = door.receiver.structuralIdentity
    #expect(before == bell.structuralIdentity)
    let mark = try #require(door._turnList.first { $0.box == 0 })
    let recorded = door._take(mark)
    #expect(recorded && door.recorded)
    #expect(door.receiver.structuralIdentity == before)
    #expect(door.receiver.rang)
}

@Test func receiptAppliesOnlyToTheCheckedReceiver() {
    #expect(Bell._swiftTLAGateRecorded)
    #expect(Door._swiftTLAGateRecorded)
    #expect(!Forwarder<SpareBell>._swiftTLAGateRecorded)
}

@Test func aliasReceiptIsLimitedToTheCheckedPayload() {
    #expect(Inbox._swiftTLAGateRecorded)
    #expect(!SendableInbox<Int>._swiftTLAGateRecorded)
}
