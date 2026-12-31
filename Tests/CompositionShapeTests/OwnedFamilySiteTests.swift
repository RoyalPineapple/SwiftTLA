@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedFamilySiteTests {
    private struct Seed: RandomNumberGenerator {
        let value: UInt64
        mutating func next() -> UInt64 { value }
    }

    @Test(arguments: [UInt64(0), 3])
    func linkedFamiliesConsumeOneStartingRank(_ seed: UInt64) throws {
        var source = Seed(value: seed)
        let reference = ChoicePicker(using: &source)
        let first = reference.index(below: 2) == 1
        #expect(first == (seed == 0))
        let next = reference.index(below: 1_000_000)

        let starts = try _CheckedSubject<DynamicLinkedFamily>.initialMachines(copies: ["workers": 1])
        let start = try #require(starts.first)
        let id = MemberID<DynamicFamilyWorker>(number: 1)
        var desk = start
        let childPicker = ChoicePicker(using: &source)
        var schedule = _TurnOrder()
        try MachineRun.run(&desk, input: .hire(id: id), schedule: &schedule, picking: childPicker) { _, _ in }
        #expect(schedule.execution.inputCommitted && schedule.execution.committed == 1)
        #expect(try desk._liveState.$workers[id]?.member.order == [first])
        #expect(childPicker.index(below: 1_000_000) == next)

        // Explicit checking keeps the same domain order and can replay either binding.
        var hired = start
        try hired.step(.hire(id: id))
        let records = try hired.successors().compactMap { step -> Bool? in
            guard case ._inside_workers(id, .record(process: let member)) = step.action else { return nil }
            return member
        }
        #expect(records == [false, true])
        try hired.step(._inside_workers(id, .record(process: first)))
        #expect(hired.snapshot == desk.snapshot)

        var owner = try _CheckedSubject<LinkedFamilyOwner>(configuredWith: .init())
        let ownerPicker = ChoicePicker(using: &source)
        schedule = _TurnOrder()
        try MachineRun.run(&owner, input: nil, schedule: &schedule, picking: ownerPicker) { _, _ in }
        #expect(!schedule.execution.inputCommitted && schedule.execution.committed == 1)
        #expect(try owner._liveState.order == [first])
        #expect(ownerPicker.index(below: 1_000_000) == next)
    }

    @Test("Carried room is asked only for the selected copy and its bound process turns")
    func blockedFamilyBindings() throws {
        typealias Owner = _CheckedSubject<DynamicLinkedFamily>
        let starts = try Owner.initialMachines(copies: ["workers": 2])
        var owner = try #require(starts.first)
        let id = MemberID<DynamicFamilyWorker>(number: 2)
        try owner.step(.hire(id: id))
        let left = Owner.Action._inside_workers(id, .record(process: false))
        let right = Owner.Action._inside_workers(id, .record(process: true))
        let row = try owner.steps()
        let site = try #require(row.first { $0.action == left }?.inside)
        #expect(row.filter { $0.inside == site }.map(\.action) == [left, right])

        #expect(try blocked(owner, at: site, checks: 2) == [left, right])
        #expect(try blocked(owner, at: site, checks: 1, stop: true) == [left])
        #expect(try blocked(owner, at: site, for: right, checks: 1) == [right])
        #expect(try blocked(owner, at: site, for: ._inside_workers(MemberID(number: 1), .record(process: true)), checks: 0).isEmpty)
        try owner.step(left)
        try owner.step(.resume(id: id))
        try owner.step(.deliver_self__send_workers(id))
        #expect(try blocked(owner, at: site, checks: 2) == [right])
        try owner.step(right)
        #expect(try owner._liveState.$workers[id]?.member.order == [false, true])
    }

    private func blocked<S: SystemSpecification>(
        _ owner: SystemSnapshot<S>, at site: Int, for selected: S.Action? = nil, checks: Int, stop: Bool = false
    ) throws -> [S.Action] {
        var rejected: [S.Action] = []
        var admissions = 0
        try owner._visitSystemInside(site, for: selected, resuming: nil, services: nil, room: {
            admissions += 1
            return false
        }) { event in
            guard case .capacityRejected(let action) = event else {
                Issue.record("A blocked family turn must not enter the worker")
                return false
            }
            rejected.append(action)
            return !stop
        }
        #expect(admissions == checks)
        return rejected
    }

    @Test("An owner with a linked member reports only bindings still at the blocked site")
    func blockedOwnerBindings() throws {
        typealias Owner = _CheckedSubject<LinkedFamilyOwner>
        let start = try Owner(configuredWith: .init())
        let left = Owner.Action._inside_self(.record(process: false))
        let right = Owner.Action._inside_self(.record(process: true))
        let row = try start.steps()
        let site = try #require(row.first { $0.action == left }?.inside)
        #expect(try blocked(start, at: site, checks: 2) == [left, right])
        for (finished, pending) in [(left, right), (right, left)] {
            var owner = start
            try owner.step(finished)
            #expect(try blocked(owner, at: site, checks: 2) == [pending])
            #expect(try blocked(owner, at: site, for: finished, checks: 1).isEmpty)
            #expect(try blocked(owner, at: site, for: pending, checks: 1) == [pending])
            // The remaining binding is current, but the authored order guard refuses it.
            #expect(try owner.successors().isEmpty)
        }
    }

    private struct State: Equatable {
        let order: [Bool]
        let done: Bool
        let accepted: Bool

        init(_ order: [Bool], _ done: Bool, _ accepted: Bool = false) {
            self.order = order
            self.done = done
            self.accepted = accepted
        }
    }

    @Test func direct() throws {
        try check(_CheckedSubject<DirectFamilyRoom>(configuredWith: .init()), name: "family_record",
                  record: { ._inside_family(.record(process: $0)) }, finish: ._inside_sibling(.finish), input: .accept) {
            State($0.family.order, $0.sibling.done, $0.accepted)
        }
    }

    @Test func nested() throws {
        try check(_CheckedSubject<NestedFamilyRoom>(configuredWith: .init()), name: "shelf_family_record",
                  record: { ._inside_shelf(._inside_family(.record(process: $0))) }, finish: ._inside_sibling(.finish), input: .accept) {
            State($0.shelf.family.order, $0.sibling.done, $0.accepted)
        }
    }

    private func check<S: SystemSpecification>(
        _ start: SystemSnapshot<S>, name: String, record: (Bool) -> S.Action,
        finish: S.Action, input: S.Action, read: (S.Model) -> State
    ) throws where S.Model: _LinkedComposable, S.Model._Turn == _OwnedTurn {
        let model = try start._liveState
        let turns = model._turnList
        #expect(turns.map(\.number) == [1, 1, 2])
        #expect(turns.map { S.Model._linkedName($0) } == [name, name, "sibling_finish"])
        #expect(start.layout.count == 2)

        // The raw checker row precedes distinct-transition projection. Each
        // typed action must refer to the binding whose actual state it produced.
        let row = try start.steps()
        let actions = [input, record(false), record(true), finish]
        #expect(row.map(\.inside) == [nil, 1, 1, 2])
        #expect(row.map(\.action) == actions)
        let states = try row.map { read(try $0.successor._liveState) }
        #expect(states == [State([], false, true), State([false], false), State([true], false), State([], true)])
        let successors = try start.successors()
        #expect(successors.map(\.action) == actions)
        for site in [1, 2] {
            let expected = row.filter { $0.inside == site }
            var count = 0
            try start.visitSite(site, on: start.row, for: nil, services: nil) { event in
                guard case .step(let step) = event, step.visible else { return true }
                try #require(count < expected.count)
                let match = expected[count]
                #expect(step.action == match.action)
                #expect(step.successor.snapshot == match.successor.snapshot)
                count += 1
                return true
            }
            #expect(count == (site == 1 ? 2 : 1))
        }

        // A strict run cannot skip the family pick to take its sibling.
        var blocked = start
        var schedule = _TurnOrder()
        #expect(throws: GeneratedMachineError.ambiguousAction) {
            try MachineRun.run(&blocked, input: nil, schedule: &schedule) { _, _ in }
        }
        #expect(!schedule.execution.hasCommitted && blocked.snapshot == start.snapshot)
        // When an input was offered, just that first commit survives the same ambiguity.
        #expect(throws: GeneratedMachineError.ambiguousAction) { try blocked.sendTakingOnlyOutcome(input) }
        let accepted = try #require(row.first)
        #expect(blocked.snapshot == accepted.successor.snapshot)

        for first in [false, true] {
            var remaining = start
            try remaining.step(record(first))
            #expect(try self.blocked(remaining, at: 1, checks: 2) == [record(!first)])
            #expect(try self.blocked(remaining, at: 1, for: record(first), checks: 1).isEmpty)
            let rest = try remaining.successors()
            #expect(rest.map(\.action) == [input, record(!first), finish])
            try remaining.sendTakingOnlyOutcome(input)
            #expect(try self.blocked(remaining, at: 1, checks: 2).isEmpty)
            #expect(try self.blocked(remaining, at: 2, checks: 1).isEmpty)
            #expect(try read(remaining._liveState) == State([first, !first], true, true))
        }

        // After the input the three internal commits must rotate through
        // sites 1,2,1. Rank is drawn once at the family site.
        var observed: Set<Bool> = []
        for seed in [UInt64(0), 3] {
            var source = Seed(value: seed)
            let reference = ChoicePicker(using: &source)
            let first = reference.index(below: 2) == 1
            observed.insert(first)
            var machine = start
            let picker = ChoicePicker(using: &source)
            var schedule = _TurnOrder()
            var trace: [State] = []
            try MachineRun.run(&machine, input: input, schedule: &schedule, picking: picker, everyStep: true) { _, step in
                trace.append(read(try step._liveState))
            }
            #expect(schedule.execution.inputCommitted && schedule.execution.committed == 3)
            #expect(trace == [State([], false, true), State([first], false, true),
                              State([first], true, true), State([first, !first], true, true)])
            var app = start
            _ = try app.send(input, using: &source)
            #expect(app.snapshot == machine.snapshot)
        }
        #expect(observed == [false, true])
    }

    @Test func directEmpty() throws {
        try checkEmpty(_CheckedSubject<DirectEmptyFamilyRoom>(configuredWith: .init()), finish: ._inside_sibling(.finish)) {
            $0.sibling.done && $0.family.seen.isEmpty
        }
    }

    @Test func nestedEmpty() throws {
        try checkEmpty(_CheckedSubject<NestedEmptyFamilyRoom>(configuredWith: .init()), finish: ._inside_sibling(.finish)) {
            $0.sibling.done && $0.shelf.family.seen.isEmpty
        }
    }

    private func checkEmpty<S: SystemSpecification>(
        _ start: SystemSnapshot<S>, finish: S.Action, completed: (S.Model) -> Bool
    ) throws where S.Model: _LinkedComposable, S.Model._Turn == _OwnedTurn {
        #expect(start.layout.count == 2)
        let turns = try start._liveState._turnList
        #expect(turns.map(\.number) == [2])
        #expect(turns.map { S.Model._linkedName($0) } == ["sibling_finish"])
        let row = try start.steps()
        #expect(row.map(\.inside) == [2])
        #expect(row.map(\.action) == [finish])
        for site in [1, 2] {
            var count = 0
            try start.visitSite(site, on: start.row, for: nil, services: nil) { event in
                guard case .step(let step) = event, step.visible else { return true }
                #expect(step.action == finish)
                count += 1
                return true
            }
            #expect(count == (site == 1 ? 0 : 1))
        }
        var machine = start
        var schedule = _TurnOrder()
        try MachineRun.run(&machine, input: nil, schedule: &schedule) { _, _ in }
        #expect(!schedule.execution.inputCommitted && schedule.execution.committed == 1)
        #expect(try completed(machine._liveState))
        #expect(try machine.successors().isEmpty)
    }
}
