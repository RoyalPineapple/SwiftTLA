@testable import CheckFixtures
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
        // UnrecordedLamp (below) holds no members, and this target runs no gate plugin.
        let report = try await #check(UnrecordedLamp.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
        let notice = try #require(report.gateNotice)
        #expect(notice.contains("No current SwiftTLAGate record for UnrecordedLamp"))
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

/// A model with members in this plugin-free target: its check must stop, since only the gate reads the whole module.
@TLAModel
struct UnrecordedLamp {
    private(set) var on = false
    @Action mutating func toggle() { on = !on }
}

@TLAModel
struct UnrecordedHolder {
    @Owned private(set) var lamp = UnrecordedLamp()
    @Action mutating func press() { lamp.toggle() }
}

@TLAModel
struct UnrecordedLinkedHolder {
    @Linked var lamp = UnrecordedLamp()
    @Action mutating func press() throws { try $lamp.send(.toggle) }
}

@TLAModel
struct UnrecordedCopiesHolder {
    @Owned private(set) var lamps: [MemberID<UnrecordedLamp>: UnrecordedLamp] = [:]
    @Action mutating func add(_ id: MemberID<UnrecordedLamp>) throws {
        try #when(lamps[id] == nil)
        lamps[id] = UnrecordedLamp()
    }
}

extension GateRecordTests {
    /// Whatever machine runs these, the check of a model that declares members stops without its record.
    @Test func aModelWithMembersIsNotCheckedWithoutItsRecord() async throws {
        #expect(UnrecordedHolder._swiftTLAHoldsMembers && UnrecordedLinkedHolder._swiftTLAHoldsMembers)
        #expect(UnrecordedCopiesHolder._swiftTLAHoldsMembers && !UnrecordedLamp._swiftTLAHoldsMembers)
        #expect(!UnrecordedHolder._swiftTLAGateRecorded)
        await Self.expectRefused("UnrecordedHolder") { _ = try await #check(UnrecordedHolder.self) }
        await Self.expectRefused("UnrecordedLinkedHolder") { _ = try await #check(UnrecordedLinkedHolder.self) }
        await Self.expectRefused("UnrecordedCopiesHolder") {
            _ = try await #check(UnrecordedCopiesHolder.self, copies: [\.lamps: 2])
        }
    }

    private static func expectRefused(_ name: String, _ check: () async throws -> Void) async {
        await withKnownIssue {
            await #expect(throws: CheckReportUnavailable.self) { try await check() }
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("\(name) holds members, so #check needs the SwiftTLAGate record") }
                && issue.comments.contains { $0.rawValue.contains(#"plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]"#) }
        }
    }

    @Test func movedFixturesCarryTheirRecord() {
        #expect(TwoRingCascade._swiftTLAGateRecorded)
        #expect(CommitHolder._swiftTLAGateRecorded)
        #expect(CopiesRoom._swiftTLAGateRecorded)
        #expect(ConfiguredNestedWriters._swiftTLAGateRecorded)
    }
}
