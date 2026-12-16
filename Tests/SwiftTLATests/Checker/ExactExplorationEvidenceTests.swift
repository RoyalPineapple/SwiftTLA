import SwiftTLA
import SwiftTLAMacros
import Testing

struct ExactExplorationEvidenceTests {
    private typealias Machine = ExactExplorationCounter.Machine
    private typealias Scenario = Machine.ValidationScenario

    @Test("Exact exploration requires complete snapshots, every legal start, exhaustion, and the requested checks")
    func strictScope() throws {
        let scenario = Scenario.run("all starts", checking: [.Bounded], deadlock: nil)
        let exact = try scenario.checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(exact.stateComparison == .exact)
        #expect(exact.context.enumeratesAllInitialStates)
        #expect(Set(exact.startingSnapshots.map(\.state.value)) == [0, 1])
        #expect(exact.coverage.context.traversal?.distinctStates == 3)
        #expect(exact.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]).isEmpty)
        #expect(exact.coverage.exactExplorationUnmetReasons(requiring: [.BelowTwo], checkDeadlock: true)
            == [.propertiesNotSelected([.BelowTwo]), .deadlockNotSelected])
        #expect(try scenario.explore(maximumStates: 3, stateComparison: .exact).stateComparison == .exact)

        let fingerprint = try scenario.checkReport(maximumStates: 3)
        #expect(fingerprint.stateComparison == .fingerprint64)
        #expect(fingerprint.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.fingerprintComparison])
        #expect(fingerprint.propertyResults[.Bounded]?.observed == .satisfied)

        let view = try Scenario.run("by parity", checking: [.Bounded], deadlock: nil, view: .parity)
            .checkReport(maximumStates: 3, stateComparison: .fingerprint64)
        #expect(view.stateComparison == .exact)
        #expect(view.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.projectedSearch])

        let start = try Machine.makeMachine(.init(value: 0))
        let single = try start.checkReport(properties: [.Bounded], checkDeadlock: false, maximumStates: 3,
                                           stateComparison: .exact)
        #expect(single.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.startsNotExhaustive(.currentSnapshot)])

        let limited = try scenario.checkReport(maximumStates: 1, stateComparison: .exact)
        #expect(limited.stateComparison == .exact)
        #expect(limited.coverage.exactExplorationUnmetReasons(requiring: [.Bounded])
            == [.searchStopped(.stateLimit), .propertiesUndetermined([.Bounded])])
    }

    @Test("A decisive expected violation is preserved even when strict exploration is incomplete")
    func expectedViolation() throws {
        let scenario = Scenario.run("expected counterexample", checking: [], expectingViolations: [.BelowTwo], deadlock: nil)
        let report = try scenario.checkReport(maximumStates: 3, stateComparison: .exact)
        let evidence = report.coverage
        #expect(evidence.propertyResults[.BelowTwo]?.expected == .violated)
        #expect(evidence.propertyResults[.BelowTwo]?.observed == .violated)
        #expect(evidence.selectionSummary == .metWithinScope)
        #expect(evidence.exactExplorationUnmetReasons(requiring: [.BelowTwo]) == [.searchStopped(.counterexample)])
    }
}

@TLAModel
struct ExactExplorationCounter {
    var value: Int = oneOf(0...1)

    @Action("advance") mutating func advance() {
        require(value < 2)
        value += 1
    }

    @Invariant("Bounded") var bounded: Bool { value <= 2 }
    @Invariant("BelowTwo") var belowTwo: Bool { value < 2 }
    @StateView("parity") var parity: Int { value % 2 }
}
