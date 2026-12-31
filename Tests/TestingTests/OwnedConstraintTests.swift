@testable import CheckFixtures
@_spi(Checking) import SwiftTLA
import Testing

struct OwnedConstraintTests {
    @Test func memberActionQueriesLocalInputAtEntry() throws {
        var machine = try _CheckedSubject<GuardedPanel>(configuredWith: .init())
        #expect(try machine.isEnabled(.press))
        try machine.step(.press)
        #expect(try machine._systemModelForStep().lamp.on)
        try machine.step(.lock)
        let locked = machine.snapshot
        #expect(try !machine.isEnabled(.press))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")) {
            try machine.step(.press)
        }
        #expect(machine.snapshot == locked)
    }

    @Test func authoredFilterSeesTheChildAtEachEndpoint() throws {
        var machine = try _CheckedSubject<OwnedPanel>(configuredWith: .init())
        for presses in 0...2 {
            if presses > 0 { try machine.step(.press) }
            let panel = try machine._systemModel()
            let actual = try machine.satisfiesStateConstraint()
            #expect(panel.admitted == (presses != 1))
            #expect(actual == panel.admitted)
        }
    }

    @Test func admissionIsIndependentOfSelectedProperties() throws {
        let start = try _CheckedSubject<OwnedPanel>(configuredWith: .init())
        let twin = try _CheckedSubject<UnconstrainedPanel>(configuredWith: .init())
        let limited = try start.checkReport(properties: [], checkDeadlock: false, maximumStates: 4)
        let full = try twin.checkReport(properties: [], checkDeadlock: false, maximumStates: 4)
        guard case .exhausted(let retained) = limited.outcome,
              case .exhausted(let unrestricted) = full.outcome else {
            Issue.record("Both complete searches must finish")
            return
        }
        #expect(retained.stateCount == 1 && retained.edgeCount == 0)
        #expect(unrestricted.stateCount == 2 && unrestricted.edgeCount == 2)
        #expect(_CheckedSubject<OwnedPanel>.stateConstraintNames == ["admitted"])
        #expect(_CheckedSubject<OwnedPanel>.hasStateConstraintForReport == true)
        #expect(_CheckedSubject<UnconstrainedPanel>.stateConstraintNames.isEmpty)
        let check = try start.checkReport(properties: [.off], checkDeadlock: false, maximumStates: 4)
        guard case .counterexample(let evidence) = check.outcome else {
            Issue.record("The first press must violate off at the boundary")
            return
        }
        #expect(evidence.admission == .excludedByStateConstraint)
        #expect(evidence.trace.count == 2)
        var boundary = start
        try boundary.step(.press)
        #expect(evidence.trace.map(\.state) == [start.snapshot, boundary.snapshot])
        #expect(evidence.trace.last?.action == .press)
        #expect(retained.transitions[start.snapshot]?.isEmpty == true)
        var lit = twin
        try lit.step(.press)
        #expect(unrestricted.transitions[twin.snapshot]?.map(\.target) == [lit.snapshot])
        #expect(unrestricted.transitions[lit.snapshot]?.map(\.target) == [twin.snapshot])
    }

    @Test func sameNamedChildAndOwnerBothFilter() throws {
        #expect(_CheckedSubject<FilteredPanel>.stateConstraintNames == ["Admitted", "lamp_Admitted"])
        let start = try _CheckedSubject<FilteredPanel>(configuredWith: .init())
        #expect(try start.satisfiesStateConstraint())
        var child = start
        try child.step(.press)
        #expect(try child._systemModelForStep().admitted)
        #expect(try !child.satisfiesStateConstraint())
        var owner = start
        try owner.step(.lock)
        #expect(try owner._systemModelForStep().lamp.admitted)
        #expect(try !owner.satisfiesStateConstraint())
    }

    @Test func fieldOnlyFilterAvoidsProbingOtherProcesses() throws {
        let machine = try _CheckedSubject<FieldFilteredPanel>(configuredWith: .init())
        #expect(try machine.satisfiesStateConstraint())
        #expect(throws: NativeMachineEvaluationError.self) { _ = try machine._systemModel() }
    }

    @Test func ownerProbeThroughAGetterSelectsOnlyTheRequestedAction() throws {
        let machine = try _CheckedSubject<GetterFilteredPanel>(configuredWith: .init())
        #expect(try machine.satisfiesStateConstraint())
        // The input and the sibling's turn compete. Only an idle observation needs to probe the sibling.
        var authored = try machine._systemModelForStep()
        try authored.press()
        let after = try machine._systemStored(authored)
        var scheduled = machine
        try scheduled.step(.press)
        #expect(scheduled.snapshot == after.snapshot)
        let panel = try scheduled._systemModelForStep()
        #expect(panel.lamp.on && !panel.other.finished)
        #expect(try !scheduled.satisfiesStateConstraint())

        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")) {
            try scheduled.step(.press)
        }
        #expect(scheduled.snapshot == after.snapshot)
        do {
            _ = try scheduled._systemModel()
            Issue.record("Observing idle must reach the sibling's failing finish step")
        } catch NativeMachineEvaluationError.assertionFailed(let place, _) {
            #expect(place.contains("OwnedMoveFixtures.swift"))
        }
    }

    @Test func ownerProbeUsesTheCompleteHolder() throws {
        var machine = try _CheckedSubject<QueryFilteredPanel>(configuredWith: .init())
        #expect(try machine.satisfiesStateConstraint())
        try machine.step(.press)
        #expect(try !machine.satisfiesStateConstraint())
    }

    @Test("Check each live ID, including the last survivor after removing the first")
    func dynamicChildAdmission() throws {
        typealias Machine = _CheckedSubject<FilteredBank>
        let first = MemberID<BoundedLamp>(number: 1)
        let second = MemberID<BoundedLamp>(number: 2)
        let starts = try Machine.initialMachines(copies: ["lamps": 2])
        try #require(starts.count == 1)
        let empty = try #require(starts.first)
        #expect(Machine.stateConstraintNames == ["lamps_Admitted"])
        #expect(try empty.satisfiesStateConstraint())

        var one = empty
        try one.step(.add(id: first))
        var two = empty
        try two.step(.add(id: second))
        var both = one
        try both.step(.add(id: second))
        #expect(try both.satisfiesStateConstraint())

        for id in [first, second] {
            var mixed = both
            try mixed.step(.toggle(id: id))
            #expect(try !mixed.satisfiesStateConstraint())
            var retired = mixed
            try retired.step(.remove(id: id))
            #expect(try retired.satisfiesStateConstraint())
            #expect(retired.snapshot == (id == first ? two.snapshot : one.snapshot))
            try mixed.step(.remove(id: id == first ? second : first))
            #expect(try !mixed.satisfiesStateConstraint())
            try mixed.step(.remove(id: id))
            #expect(mixed.snapshot == empty.snapshot)
        }

        let report = try empty.checkReport(properties: [], checkDeadlock: false, maximumStates: 4)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Only rosters of switched-off lamps can be retained")
            return
        }
        let rows = graph.transitions
        #expect(graph.stateCount == 4 && graph.edgeCount == 8)
        #expect(Set(rows.keys) == [empty.snapshot, one.snapshot, two.snapshot, both.snapshot])
        #expect(Set(rows[empty.snapshot, default: []].map(\.target)) == [one.snapshot, two.snapshot])
        #expect(Set(rows[both.snapshot, default: []].map(\.target)) == [one.snapshot, two.snapshot])
        for sole in [one, two] {
            #expect(Set(rows[sole.snapshot, default: []].map(\.target)) == [empty.snapshot, both.snapshot])
        }
    }
}
