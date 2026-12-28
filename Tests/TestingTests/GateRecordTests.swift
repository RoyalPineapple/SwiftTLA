@testable import CheckFixtures
@testable import GateRecordFixtures
import ParityModels
import SwiftTLA
import SwiftTLAGateCore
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
    }

    /// UnrecordedLamp (below) holds no members, and this target runs no gate plugin: no record, no report.
    @Test func aMissingRecordStopsTheCheck() async {
        await Self.expectRefused("UnrecordedLamp") { _ = try await #check(UnrecordedLamp.self) }
    }
}

/// An imported record with the same model name must never cover this test target.
@TLAModel
private struct PrivateCounter {
    private(set) var value = 0

    @Action mutating func reset() { value = 0 }
}

extension GateRecordTests {
    @Test func aTestableImportCannotSupplyTheCurrentModulesRecord() async {
        #expect(!PrivateCounter._swiftTLAGateRecorded)
        #expect(privateCounterIsRecorded)
        await Self.expectRefused("PrivateCounter") { _ = try await #check(PrivateCounter.self) }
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

    @Test func aStaleRecordStopsTheCheck() async {
        await Self.expectRefused("StaleCounter") { _ = try await #check(StaleCounter.self) }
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

struct UnrecordedDoor: CheckableModel {
    typealias Machine = UnrecordedHolder.Machine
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
    /// Sending on a link and emitting a holder output require the target's typed demand record
    /// at compile time. Exercise the review case as authored input to the whole-module gate.
    @Test func aReviewBypassReceivesNoRecord() throws {
        let source = #"""
            @TLAModel struct UnrecordedLamp {
                private(set) var on = false
                @Action mutating func toggle() { on = !on }
            }
            @TLAModel
            struct UnrecordedLinkedHolder {
                @Linked var lamp = UnrecordedLamp()
                @Action mutating func press() throws { try $lamp.send(.toggle) }
            }

            @TLAModel
            struct UnrecordedArrivingHolder {
                @Outputs enum Output: Hashable, Sendable { case heard }
                @Owned private(set) var lamp = UnrecordedSignalLamp()
                private(set) var heard = 0
                @Action mutating func press() throws {
                    try #when(heard == 0)
                    try lamp.turnOn()
                }
                @Outputs(of: \Self.lamp) private mutating func lampSaid(_ output: UnrecordedSignalLamp.Output) {
                    heard += 1
                    outputs.heard()
                }
                @Invariant var viaArriving: Bool { _swiftTLAArriving == nil || _swiftTLAArriving!.isEmpty }
            }

            @TLAModel
            struct UnrecordedSignalLamp {
                @Outputs enum Output: Hashable, Sendable { case lit }
                private(set) var on = false
                @Action mutating func turnOn() throws {
                    try #when(!on)
                    on = true
                    outputs.lit()
                }
            }
            """#
        let checked = Gate.check(source: source, file: #fileID)
        let linked = try #require(checked.memberRecords.first { $0.name == "UnrecordedLinkedHolder" })
        #expect(!SwiftTLAGateRecord()._record_SwiftTLATestingTests.contains(linked.key))
        #expect(checked.diagnostics.contains { $0.message.contains("_swiftTLAArriving") })
        #expect(!checked.memberRecords.contains { $0.name == "UnrecordedArrivingHolder" })
    }

    /// From the review of PR 647 (soundness/review-647, Door.swift): a hand-written type that names a holder's machine
    /// has no record of its own, so it is not checked either.
    @Test func aTypeThatBorrowsAMachineIsNotChecked() async {
        await Self.expectRefused("UnrecordedDoor") { _ = try await #check(UnrecordedDoor.self) }
    }

    /// Whatever machine runs these, the check of a model that declares members stops without its record.
    @Test func aModelWithMembersIsNotCheckedWithoutItsRecord() async throws {
        #expect(!UnrecordedHolder._swiftTLAGateRecorded)
        await Self.expectRefused("UnrecordedHolder") { _ = try await #check(UnrecordedHolder.self) }
        await Self.expectRefused("UnrecordedCopiesHolder") {
            _ = try await #check(UnrecordedCopiesHolder.self, copies: [\.lamps: 2])
        }
    }

    private static func expectRefused(_ name: String, _ check: () async throws -> Void) async {
        await withKnownIssue {
            await #expect(throws: CheckReportUnavailable.self) { try await check() }
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("#check needs the SwiftTLAGate record of the target that declares \(name),") }
                && issue.comments.contains { $0.rawValue.contains(#"    plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]"#) }
        }
    }

    @Test func movedFixturesCarryTheirRecord() {
        #expect(TwoRingCascade._swiftTLAGateRecorded)
        #expect(CommitHolder._swiftTLAGateRecorded)
        #expect(CopiesRoom._swiftTLAGateRecorded)
        #expect(ConfiguredNestedWriters._swiftTLAGateRecorded)
    }
}
