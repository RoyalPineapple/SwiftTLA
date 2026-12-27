@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedFamilySiteTests {
    private struct Seed: RandomNumberGenerator {
        let value: UInt64
        mutating func next() -> UInt64 { value }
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
        try check(DirectFamilyRoom.Machine.makeMachine(), name: "family_record",
                  record: { ._inside_family(.record(process: $0)) }, finish: ._inside_sibling(.finish), input: .accept) {
            State($0.family.order, $0.sibling.done, $0.accepted)
        }
    }

    @Test func nested() throws {
        try check(NestedFamilyRoom.Machine.makeMachine(), name: "shelf_family_record",
                  record: { ._inside_shelf(._inside_family(.record(process: $0))) }, finish: ._inside_sibling(.finish), input: .accept) {
            State($0.shelf.family.order, $0.sibling.done, $0.accepted)
        }
    }

    private func check<S: SystemSpecification>(
        _ start: SystemMachine<S>, name: String, record: (Bool) -> S.Action,
        finish: S.Action, input: S.Action, read: (S.Model) -> State
    ) throws where S.Model: _LinkedComposable, S.Model._Turn == _OwnedTurn {
        let model = try start._liveState
        let turns = model._turnList
        #expect(turns.map(\.number) == [1, 1, 2])
        #expect(turns.map { S.Model._linkedName($0) } == [name, name, "sibling_finish"])
        #expect(MachineRun.insideStepCount(of: start) == 2)

        // The raw checker row precedes distinct-transition projection. Each
        // typed action must refer to the binding whose actual state it produced.
        var context = CheckingContext(registers: SystemMachine<S>.CheckingRegisters())
        let row = try start.steps(checking: &context)
        let actions = [record(false), record(true), finish]
        #expect(row.map(\.inside) == [1, 1, 2])
        #expect(row.map(\.action) == actions)
        let states = try row.map { read(try $0.machine._liveState) }
        #expect(states == [State([false], false), State([true], false), State([], true)])
        let successors = try start.successors()
        #expect(successors.map(\.action) == actions)
        let groups = try start._liveMemberOutcomes(1)
        #expect(groups.map(\.count) == [2])
        #expect(groups.flatMap { $0.map { $0.machine.snapshot } } == row.prefix(2).map { $0.machine.snapshot })
        let sibling = try start._liveInsideOutcomes(2)
        #expect(sibling.map { $0.machine.snapshot } == row.suffix(1).map { $0.machine.snapshot })

        // Neither the sibling nor the waiting request may jump a blocked pick.
        var blocked = start
        #expect(throws: GeneratedMachineError.ambiguousAction) { try blocked.sendTakingOnlyOutcome(input) }
        #expect(blocked.snapshot == start.snapshot)

        for first in [false, true] {
            var remaining = start
            try remaining.step(record(first))
            let rest = try remaining.successors()
            #expect(rest.map(\.action) == [record(!first), finish])
            try remaining.sendTakingOnlyOutcome(input)
            #expect(try read(remaining._liveState) == State([first, !first], true, true))
        }

        // Rank is drawn once at the family site. The three commits must rotate
        // through sites 1,2,1. A waiting input comes after all three.
        var observed: Set<Bool> = []
        for seed in [UInt64(0), 3] {
            var source = Seed(value: seed)
            let reference = ChoicePicker(using: &source)
            let first = reference.index(below: 2) == 1
            observed.insert(first)
            var machine = start
            let picker = ChoicePicker(using: &source)
            var committed = 0
            var trace: [State] = []
            let ran = try ChoicePicker.$current.withValue(picker) {
                try machine._liveRunOnModel(input, everyStep: true, guarded: true, committed: &committed) { _, step in
                    trace.append(read(try step._liveState))
                }
            }
            #expect(ran)
            #expect(committed == 4)
            #expect(trace == [State([first], false), State([first], true),
                              State([first, !first], true), State([first, !first], true, true)])
            var app = start
            _ = try app.send(input, using: &source)
            #expect(app.snapshot == machine.snapshot)
        }
        #expect(observed == [false, true])
    }

    @Test func directEmpty() throws {
        try checkEmpty(DirectEmptyFamilyRoom.Machine.makeMachine(), finish: ._inside_sibling(.finish)) {
            $0.sibling.done && $0.family.seen.isEmpty
        }
    }

    @Test func nestedEmpty() throws {
        try checkEmpty(NestedEmptyFamilyRoom.Machine.makeMachine(), finish: ._inside_sibling(.finish)) {
            $0.sibling.done && $0.shelf.family.seen.isEmpty
        }
    }

    private func checkEmpty<S: SystemSpecification>(
        _ start: SystemMachine<S>, finish: S.Action, completed: (S.Model) -> Bool
    ) throws where S.Model: _LinkedComposable, S.Model._Turn == _OwnedTurn {
        #expect(MachineRun.insideStepCount(of: start) == 2)
        let turns = try start._liveState._turnList
        #expect(turns.map(\.number) == [2])
        #expect(turns.map { S.Model._linkedName($0) } == ["sibling_finish"])
        var context = CheckingContext(registers: SystemMachine<S>.CheckingRegisters())
        let row = try start.steps(checking: &context)
        #expect(row.map(\.inside) == [2])
        #expect(row.map(\.action) == [finish])
        let first = try start._liveInsideOutcomes(1)
        let second = try start._liveInsideOutcomes(2)
        #expect(first.isEmpty)
        #expect(second.count == 1)
        var machine = start
        var committed = 0
        try MachineRun.run(&machine, input: nil, committed: &committed) { _, _ in }
        #expect(committed == 1)
        #expect(try completed(machine._liveState))
        #expect(try machine.successors().isEmpty)
    }
}
