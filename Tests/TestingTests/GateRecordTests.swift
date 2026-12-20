import GateRecordFixtures
import SwiftTLATesting
import Testing

@Suite struct GateRecordTests {
    @Test func theModelTargetSuppliesTheRecordEvenForPrivateAndRenamedModels() async throws {
        #expect(privateCounterIsRecorded)
        let report = try await #check(RecordedCounter.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
        #expect(report.gateNotice == nil)
    }

    @Test func aMissingRecordLeavesTheCheckAndItsOutcomeIntact() async throws {
        let report = try await #check(CyclingCounter.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 3)
        let notice = try #require(report.gateNotice)
        #expect(notice.contains("No SwiftTLAGate record for CyclingCounter"))
        #expect(report.description.contains(notice))
    }
}
