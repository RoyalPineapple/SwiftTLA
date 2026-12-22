@testable import GateRecordFixtures
import ParityModels
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

@Suite struct GateRecordTests {
    @Test func theModelTargetSuppliesTheRecordEvenForPrivateAndRenamedModels() async throws {
        #expect(privateCounterIsRecorded)
        let entries = SwiftTLAGateRecord()._record_GateRecordFixtures
        #expect(entries.contains { $0.hasPrefix("SwiftTLAGateRecord.swift:RecordedCounter:") })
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
        #expect(notice.contains("No current SwiftTLAGate record for CyclingCounter"))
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

extension GateRecordTests {
    @Test func equallyNamedNestedModelsHaveTheirOwnRecords() {
        #expect(CounterScope.Counter._swiftTLAGateRecorded)
        #expect(LeftCounter._swiftTLAGateRecorded)
        #expect(RightCounter._swiftTLAGateRecorded)
        #expect(LeftCounter.Counter._swiftTLAGateRecorded)
        #expect(RightCounter.Counter._swiftTLAGateRecorded)
        let entries = SwiftTLAGateRecord()._record_GateRecordFixtures
        #expect(entries.contains { $0.hasPrefix("NestedCounters.swift:CounterScope.Counter:") })
        #expect(entries.contains { $0.hasPrefix("NestedCounters.swift:LeftCounter.Counter:") })
        #expect(entries.contains { $0.hasPrefix("NestedCounters.swift:RightCounter.Counter:") })
    }

    @Test func aStaleRecordReportsTheGapWithoutChangingTheOutcome() async throws {
        let report = try await #check(StaleCounter.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 1)
        #expect(report.gateNotice?.contains("No current SwiftTLAGate record for StaleCounter") == true)
    }

    @Test func everyComparisonFamilyCarriesItsOwnRecord() {
        #expect(IndependentAtomicSteps._swiftTLAGateRecorded)
        #expect(SymmetryConformanceScope2._swiftTLAGateRecorded)
        #expect(UnfairTemporalMatrix._swiftTLAGateRecorded)
        #expect(WeaklyFairTemporalMatrix._swiftTLAGateRecorded)
        #expect(StronglyFairTemporalMatrix._swiftTLAGateRecorded)
        #expect(OrderedOverflowModel._swiftTLAGateRecorded)
        #expect(CheckedAdditionPrefixInitialModel._swiftTLAGateRecorded)
    }
}
