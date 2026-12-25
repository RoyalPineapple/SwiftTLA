import Testing
@testable import SwiftTLA

@Suite struct CheckedProcessTests {
    @Test func aQualifiedDomainAndShadowedInputsUseTheCheckedBindings() throws {
        var machine = try CheckedInputLabels.Machine.makeMachine()
        #expect(Set(try machine.enabledActions()) == [.sample(process: 1), .sample(process: 2), .set(to: 1), .set(to: 2)])
        #expect(try !machine.isEnabled(.set(to: 3)))
        try machine.step(.sample(process: 1))
        try machine.step(.sample(process: 2))
        try machine.step(.set(to: 2))
        try machine.step(.put(process: 1))
        #expect(machine.state.total == 8)
        try machine.step(.put(process: 2))
        #expect(machine.state.total == 9)
    }

    @Test func aSystemAndALiveMachineNumberTurnsInAwaitOrder() throws {
        let start = try CheckedStepOrder.Machine.makeMachine()
        #expect(try start._systemInsideSteps(2).isEmpty)
        let first = try #require(try start._systemInsideSteps(1).first)
        #expect(first.action == .first)
        #expect(first.member.state.value == 1)
        #expect(try start._liveInsideOutcomes(1).map { $0.machine.snapshot } == [first.member.snapshot])
        #expect(try first.member._systemInsideSteps(1).isEmpty)
        let second = try #require(try first.member._systemInsideSteps(2).first)
        #expect(second.action == .second)
        #expect(second.member.state.value == 2)
        #expect(try first.member._liveInsideOutcomes(2).map { $0.machine.snapshot } == [second.member.snapshot])
    }

    @Test func aProcedureAtTheEndOfALoopReturnsToItsCondition() throws {
        var machine = try CheckedLoopCall.Machine.makeMachine()
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))
        try machine.step(.ready)
        let frame = TLAValue.record(["procedure": .string("Work"), "pc": .string("ready"), "parameter0": .int(0)])
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: stack) == .tuple([frame]))
        let write = try #require(try machine.enabledActions().first)
        try machine.step(write)
        #expect(machine.state.value == 7)
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: stack) == .tuple([]))
        #expect(try machine.enabledActions() == [.ready])
        try machine.step(.ready)
        #expect(try machine.enabledActions() == [.finish])
        try machine.step(.finish)
        #expect(try machine.enabledActions() == [.Terminating])
    }

    @Test func anImplicitBooleanFamilyRunsEachMemberOnce() throws {
        let start = try CheckedBooleanFamily.Machine.makeMachine()
        #expect(Set(try start.enabledActions()) == [.record(process: false), .record(process: true)])
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 5)
        let orders = Set(graph.transitions.keys.map(\.state.order))
        #expect(orders == [[], [false], [true], [false, true], [true, false]])
    }

    @Test func aPendingTurnWithoutACounterPublishesEachWriteOnce() throws {
        var machine = try CheckedProgressLoop.Machine.makeMachine()
        for value in [1, 2] {
            try machine.step(.advance)
            #expect(machine.state.value == value)
            let fields = try machine.formalProjection(of: machine.snapshot)
            #expect(fields.entries.map(\.token.description) == ["value"])
        }
        #expect(try machine.enabledActions().isEmpty)
    }

    @Test func nestedRangesAdvanceInOrderAndSkipAnEmptyRange() throws {
        let graph = try ReachabilityGraph(initialMachines: CheckedRounds.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.transitions.count == 9)
        let values = graph.transitions.keys.map(\.state.values)
        #expect(values.contains([10, 11, 20, 21]))
        #expect(values.allSatisfy { [10, 11, 20, 21].starts(with: $0) })
    }

    @Test func eachMemberAdvancesItsOwnRangeCounter() throws {
        let graph = try ReachabilityGraph(initialMachines: CheckedFamilyRounds.Machine.initialMachines(), maximumStates: 10)
        let totals = Set(graph.transitions.keys.map { $0.state.totals })
        #expect(graph.transitions.count == 9)
        for first in [0, 1, 3] {
            for second in [0, 1, 3] { #expect(totals.contains([0: first, 1: second])) }
        }
        let terminal = graph.transitions.filter { $0.value.contains { $0.action == .Terminating } }
        #expect(terminal.count == 1)
        #expect(terminal.keys.first?.state.totals == [0: 3, 1: 3])
    }

    @Test func anEmptyRangeStartsFinished() throws {
        #expect(CheckedEmptyRange().position == .finished)
        let start = try #require(CheckedEmptyRange.Machine.initialMachines().first)
        #expect(!start._hasUnfinishedProcess)
        #expect(try start.successors(for: .unreachable).isEmpty)
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 2)
        #expect(graph.transitions.count == 1)
    }

    @Test func aProcedureAtEntryWaitsForItsPeerAndThenReturns() throws {
        var machine = try CheckedHandshake.Machine.makeMachine()
        try machine.step(.wave(process: 0))
        let waiting = machine.snapshot
        // Waiting changes nothing, so it is no step.
        #expect(throws: GeneratedMachineError.self) { try machine.step(.waitForOther(process: 0)) }
        #expect(try !machine.isEnabled(.waitForOther(process: 0)))
        #expect(machine.snapshot == waiting)
        #expect(try !machine.isEnabled(.finish(process: 0)))
        try machine.step(.wave(process: 1))
        try machine.step(.waitForOther(process: 0))
        #expect(try machine.isEnabled(.finish(process: 0)))
        try machine.step(.finish(process: 0))
        #expect(machine.state.done == [0])
        let graph = try ReachabilityGraph(initialMachines: CheckedHandshake.Machine.initialMachines(), maximumStates: 20)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.keys.contains { $0.state.done == [0, 1] })
    }

    @Test func conditionalProgressKeepsTheReturnedNumberUntilItsConsumer() throws {
        let graph = try ReachabilityGraph(initialMachines: CheckedOptionalBranches.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.transitions.count == 8)
        #expect(graph.transitions.keys.contains { $0.state.value == 0 && $0.state.seen == [2, 5] })
        #expect(graph.transitions.keys.allSatisfy { $0.state.value >= 0 })
    }

    @Test func eachMemberBindsOnlyItsOwnOptionalResults() throws {
        let graph = try ReachabilityGraph(initialMachines: CheckedSelection.Machine.initialMachines(), maximumStates: 100)
        #expect(graph.transitions.count == 80)
        #expect(graph.transitions.keys.contains { $0.state.seen == [0: -1, 1: 0, 2: 3] })
    }

    @Test func twoProcedureReturnsWriteOneBindingInEachCopy() throws {
        let graph = try ReachabilityGraph(initialMachines: CheckedAlternatives.Machine.initialMachines(), maximumStates: 20)
        #expect(graph.transitions.count == 16)
        #expect(graph.transitions.keys.contains { $0.state.totals == [0: 2, 1: 5] })
    }

    @Test func aSavedValueSurvivesAnInterveningAction() throws {
        let start = try #require(CheckedInterference.Machine.initialMachines().first)
        let saved = try #require(start.successors(for: .read).first)
        let cleared = try #require(saved.successors(for: .clear).first)
        let done = try #require(cleared.successors(for: .consume).first)
        #expect(done.state.value == 0)
        #expect(done.state.observed == 2)
    }

    @Test func eachMemberCanReuseAnEntryThatOnlyItWrites() throws {
        var machine = try CheckedOwnEntry.Machine.makeMachine()
        try machine.step(.reserve(process: 1))
        try machine.step(.reserve(process: 2))
        let projected = try machine.formalProjection(of: machine.snapshot)
        #expect(Set(projected.entries.map(\.token.description)) == ["pc", "reserved", "observed"])
        try machine.step(.record(process: 2))
        try machine.step(.record(process: 1))
        #expect(machine.state.observed == [5, 4])
    }

    @Test func anAuthoredLookupUsesItsOwnKeyInsideTheMembersSavedResult() throws {
        var machine = try CheckedLookupArgument.Machine.makeMachine()
        try machine.step(.sample(process: 2))
        try machine.step(.record(process: 2))
        #expect(machine.state.totals == [2: 11])
    }

    @Test func aProcedureFrameCannotOverwriteASavedResult() throws {
        var machine = try CheckedFramedRead.Machine.makeMachine()
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))
        let slot = try #require(TLAStateProjection.Token(validating: "parameter0"))
        try machine.step(.sample)
        let entered = try machine.formalProjection(of: machine.snapshot)
        #expect(entered.value(for: stack) == .tuple([.record([
            "procedure": .string("replace"), "pc": .string("record"), "parameter0": .int(0)
        ])]))
        #expect(entered.value(for: slot) == .int(9))
        let write = try #require(try machine.enabledActions().first)
        try machine.step(write)
        let returned = try machine.formalProjection(of: machine.snapshot)
        #expect(returned.value(for: stack) == .tuple([]))
        #expect(returned.value(for: slot) == .int(0))
        try machine.step(.record)
        #expect(machine.state.value == 9)
        #expect(machine.state.observed == 2)
    }

    @Test func aProcedureRestoresEveryCallerSlot() throws {
        var machine = try CheckedFrameArguments.Machine.makeMachine()
        let text = try #require(TLAStateProjection.Token(validating: "parameter0"))
        let flag = try #require(TLAStateProjection.Token(validating: "parameter1"))
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))
        try machine.step(.begin)
        let entered = try machine.formalProjection(of: machine.snapshot)
        #expect(entered.value(for: stack) == .tuple([.record([
            "procedure": .string("receive"), "pc": .string("finish"), "parameter0": .string(""), "parameter1": .bool(false)
        ])]))
        #expect(entered.value(for: text) == .string("ready"))
        #expect(entered.value(for: flag) == .bool(true))
        let write = try #require(try machine.enabledActions().first)
        try machine.step(write)
        let returned = try machine.formalProjection(of: machine.snapshot)
        #expect(returned.value(for: text) == .string(""))
        #expect(returned.value(for: flag) == .bool(false))
        #expect(returned.value(for: stack) == .tuple([]))
        #expect(machine.state.received == "ready")
    }

    @Test func aDecisionUsedAfterTheBranchKeepsItsValue() throws {
        let graph = try ReachabilityGraph(initialMachines: CheckedKeptDecision.Machine.initialMachines(), maximumStates: 10)
        let terminal = graph.transitions.filter { $0.value.contains { $0.action == .Terminating } }
        #expect(terminal.count == 1)
        #expect(terminal.keys.first?.state.seen == [true, false])
    }
}
