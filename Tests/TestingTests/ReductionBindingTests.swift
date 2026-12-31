@testable import CheckFixtures
@testable import GateRecordFixtures
import ParityModels
import SwiftTLA
import SwiftTLAGateCore
import SwiftTLAMacros
import SwiftTLATesting
import Testing

@Suite struct ReductionBindingTests {
    @Test func theModelTargetSuppliesTheReductionEvenForPrivateAndRenamedModels() async throws {
        #expect(privateCounterHasReduction)
        #expect(CounterScope.privateHolderReduction == "CounterScope.Overnight")
        #expect(RecordedCounter._swiftTLADeclaration?.name == "RecordedCounter")
        let report = try await #check(RecordedCounter.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
    }

    @Test func aStandaloneApplicationCanRunWithoutCheckingAuthority() {
        var lamp = UnrecordedLamp()
        lamp.toggle()
        #expect(lamp.on)
        #expect(UnrecordedLamp._swiftTLAReduction == nil)
    }
}

/// An imported reduction with the same model name must never cover this test target.
@TLAModel
private struct PrivateCounter {
    private(set) var value = 0

    @Action mutating func reset() { value = 0 }
}

extension ReductionBindingTests {
    @Test func aTestableImportCannotSupplyTheCurrentModulesReduction() {
        #expect(PrivateCounter._swiftTLAValueSymmetry == nil)
        #expect(privateCounterHasReduction)
        #expect(PrivateCounter._swiftTLAReduction == nil)
    }
}

extension ReductionBindingTests {
    @Test func equallyNamedNestedModelsHaveTheirOwnReductions() {
        #expect(CounterScope.Counter._swiftTLAValueSymmetry != nil)
        #expect(LeftCounter._swiftTLAValueSymmetry != nil)
        #expect(RightCounter._swiftTLAValueSymmetry != nil)
        #expect(LeftCounter.Counter._swiftTLAValueSymmetry != nil)
        #expect(RightCounter.Counter._swiftTLAValueSymmetry != nil)
        #expect(CounterScope.Counter._swiftTLADeclaration?.name == "CounterScope.Counter")
        #expect(LeftCounter.Counter._swiftTLADeclaration?.name == "LeftCounter.Counter")
        #expect(RightCounter.Counter._swiftTLADeclaration?.name == "RightCounter.Counter")
    }

    @Test func everyComparisonFamilyCarriesItsOwnReduction() {
        #expect(IndependentAtomicSteps._swiftTLAValueSymmetry != nil)
        #expect(SymmetryConformanceScope2._swiftTLAValueSymmetry != nil)
        #expect(UnfairTemporalMatrix._swiftTLAValueSymmetry != nil)
        #expect(WeaklyFairTemporalMatrix._swiftTLAValueSymmetry != nil)
        #expect(StronglyFairTemporalMatrix._swiftTLAValueSymmetry != nil)
        #expect(OrderedOverflowModel._swiftTLAValueSymmetry != nil)
        #expect(CheckedAdditionPrefixInitialModel._swiftTLAValueSymmetry != nil)
    }
}

/// A standalone model in this plugin-free target: its check must stop, since only the gate reads the whole module.
@TLAModel
struct UnrecordedLamp {
    private(set) var on = false
    @Action mutating func toggle() { on = !on }
}

extension ReductionBindingTests {
    /// Sending on a link and emitting a holder output require the target's typed demand
    /// at compile time. Exercise the review case as authored input to the whole-module gate.
    @Test func invalidArrivingCannotBeBound() throws {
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
        #expect(checked.effects[linked.key] != nil)
        #expect(checked.diagnostics.contains { $0.message.contains("_swiftTLAArriving") })
        #expect(!checked.memberRecords.contains { $0.name == "UnrecordedArrivingHolder" })
    }

    @Test func movedFixturesCarryTheirReduction() {
        #expect(TwoRingCascade._swiftTLAValueSymmetry != nil)
        #expect(CommitHolder._swiftTLAValueSymmetry != nil)
        #expect(CopiesRoom._swiftTLAValueSymmetry != nil)
        #expect(ConfiguredNestedWriters._swiftTLAValueSymmetry != nil)
    }
}
