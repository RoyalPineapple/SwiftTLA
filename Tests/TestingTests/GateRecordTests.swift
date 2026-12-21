@testable import GateRecordFixtures
import SwiftTLA
import SwiftTLAMacros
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

/// An imported record with the same model name must never cover this test target.
@TLAModel
private struct PrivateCounter {
    private(set) var value = 0

    @Action mutating func reset() { value = 0 }
}

extension GateRecordTests {
    @Test func aTestableImportCannotSupplyTheCurrentModulesRecord() {
        #expect(!PrivateCounter._swiftTLAGateRecorded)
        #expect(privateCounterIsRecorded)
    }
}
