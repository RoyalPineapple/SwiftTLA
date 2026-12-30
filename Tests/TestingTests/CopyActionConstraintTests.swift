@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

struct CopyActionConstraintTests {
    @Test("The checker admits new and removed IDs, but never a second latch beside an unchanged one")
    func retainedGraph() throws {
        typealias Machine = _CheckedSubject<AdmissionBank>
        let starts = try Machine.initialMachines(copies: ["latches": 2])
        try #require(starts.count == 1)
        let empty = try #require(starts.first)
        let report = try empty.checkReport(properties: [], checkDeadlock: false, maximumStates: 5)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected an empty roster and two states for each single latch: \(report)")
            return
        }
        let rows = graph.transitions
        let ids = [MemberID<AdmittedLatch>(number: 1), MemberID<AdmittedLatch>(number: 2)]
        let initial = try #require(rows[empty.snapshot])
        #expect(graph.stateCount == 5 && graph.edgeCount == 8)
        #expect(report.coverage.context.actionConstraintNames == ["latches_rises"])
        try #require(initial.count == 2)
        for id in ids {
            var low = empty
            try low.step(.add(id: id))
            var high = low
            try high.step(.flip(id: id))
            #expect(initial.contains { $0.action == .add(id: id) && $0.target == low.snapshot })
            let fromLow = try #require(rows[low.snapshot])
            let fromHigh = try #require(rows[high.snapshot])
            #expect(fromLow.count == 2)
            #expect(fromLow.contains { $0.action == .remove(id: id) && $0.target == empty.snapshot })
            #expect(fromLow.contains { $0.action == .flip(id: id) && $0.target == high.snapshot })
            #expect(fromHigh.map(\.action) == [.remove(id: id)])
            #expect(fromHigh.map(\.target) == [empty.snapshot])
        }
    }

    @Test("Only IDs present at both ends compare their own before and after values")
    func survivingIDs() throws {
        typealias Machine = _CheckedSubject<AdmissionBank>
        let first = MemberID<AdmittedLatch>(number: 1)
        let second = MemberID<AdmittedLatch>(number: 2)
        var live = try #require(try Machine.initialMachines(copies: ["latches": 2]).first)
        let empty = live
        try live.step(.add(id: first))
        let sole = live
        #expect(try empty.satisfiesActionConstraint(to: sole))
        try live.step(.remove(id: first))
        #expect(live.snapshot == empty.snapshot)
        #expect(try sole.satisfiesActionConstraint(to: live))

        live = sole
        try live.step(.flip(id: first))
        let raised = live
        try live.step(.remove(id: first))
        #expect(try raised.satisfiesActionConstraint(to: live))
        let retired = live
        try live.step(.add(id: first))
        #expect(try retired.satisfiesActionConstraint(to: live))
        #expect(live.snapshot == sole.snapshot)

        // Keep driving the raw executable even when admission rejects a step.
        live = sole
        try live.step(.add(id: second))
        let both = live
        #expect(try !sole.satisfiesActionConstraint(to: both))
        try live.step(.flip(id: second))
        let mixed = live
        #expect(try !both.satisfiesActionConstraint(to: mixed))
        try live.step(.remove(id: first))
        // Zipping positions would compare the retired false latch to the surviving true one.
        let remaining = try live._liveState.latches
        #expect(remaining.count == 1)
        #expect(remaining[second]?.raised == true)
        #expect(try !mixed.satisfiesActionConstraint(to: live))

        try live.step(.flip(id: second))
        let lowered = live
        try live.step(.flip(id: second))
        #expect(try lowered.satisfiesActionConstraint(to: live))
    }

    @Test("An excluded flip of a live copy still witnesses its lifted invariant")
    func excludedCopyArrival() throws {
        typealias Machine = _CheckedSubject<RawBank>
        var live = try #require(try Machine.initialMachines(copies: ["latches": 2]).first)
        let id = MemberID<RawLatch>(number: 1)
        let safe = try #require(Machine.claimSwiftNames.first { $0.value == "latches.safe" }?.key)
        let report = try live.checkReport(properties: [safe], checkDeadlock: false, maximumStates: 6)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected an excluded flip violating latches.safe: \(report)")
            return
        }
        #expect(witness.admission == .excludedByActionConstraint)
        #expect(report.coverage.counterexampleAdmission == .excludedByActionConstraint)
        #expect(report.coverage.propertyResults[safe]?.observed == .violated)
        let empty = live.snapshot
        try live.step(.add(id: id))
        let off = live.snapshot
        try live.step(.flip(id: id))
        #expect(witness.trace.map(\.state) == [empty, off, live.snapshot])
        #expect(witness.trace.last?.action == .flip(id: id))
    }

    @Test("An empty roster cannot hide the holder's false assumption", arguments: [0, 1, 2])
    func emptyRosterAdmission(width: Int) throws {
        typealias Machine = _CheckedSubject<FixedBank>
        let copies = ["latches": width]
        #expect(throws: ExplorationError.assumptionViolated) {
            try Machine.initialMachines(configuration: .init(count: 0), copies: copies)
        }
        let admitted = try Machine.initialMachines(configuration: .init(count: 1), copies: copies)
        try #require(admitted.count == 1)
        #expect(try admitted[0]._liveState.latches.isEmpty)
    }
}
