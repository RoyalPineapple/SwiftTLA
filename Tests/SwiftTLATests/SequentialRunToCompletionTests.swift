import Testing
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

private let fixtures = "SequentialRunToCompletionFixtures.swift"

private func emitter<Model>(_ model: Model.Type, in file: String = fixtures) throws -> NativeSwiftEmitter {
    let program = try compiledFixture(model, in: file).program
    return NativeSwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: String(describing: model))))
}

/// The names of the functions the machine of `emitter`'s model declares.
private func functionNames(_ emitter: inout NativeSwiftEmitter) throws -> Set<String> {
    Set(try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self)?.name.text })
}

private func path(_ name: String, in report: MachineExecutionReport) -> MachineExecutionReport.StepPath? {
    report.actions.first { $0.name == name }?.path
}

struct SequentialRunToCompletionTests {
    @Test("send, checking and run publish only the reached arm's collection write after evaluation succeeds",
          arguments: [[3], [3, 5], [3, 5, 7]])
    func publishesCapturedCollectionOnlyOnSuccess(input: [Int]) throws {
        let start = try ConditionalCapturedCollection.Machine.makeMachine(configuration: .init(input: input))
        var sent = start
        var run = start
        if input.count == 1 {
            let failure = NativeMachineEvaluationError.indexOutOfBounds(index: 0, count: 1)
            #expect(throws: failure) { try start.successors(for: .advance) }
            #expect(throws: failure) { try sent.send(.advance) }
            #expect(throws: failure) { try run.runToCompletion(maximumSteps: 1) }
            #expect(sent.snapshot == start.snapshot)
            #expect(run.snapshot == start.snapshot)
            return
        }

        let successors = try start.successors(for: .advance)
        #expect(successors.count == 1)
        let checked = try #require(successors.first)
        try sent.send(.advance)
        #expect(try run.runToCompletion(maximumSteps: 1) == 1)
        #expect(checked.snapshot == sent.snapshot)
        #expect(run.snapshot == sent.snapshot)
        #expect(sent.state.items == (input.count == 2 ? [3, 5] : [1, 4]))
        #expect(sent.state.observed == (input.count == 2 ? 3 : 5))
        #expect(try sent.enabledActions() == [.Terminating])
    }

    @Test("a sum over the configured input run to completion equals stepping with send and equals plain Swift",
          arguments: [[Int](), [2], [3, 1, 2, 3, 0, -1], [-1, -1, 3, 3, 3, 2, 0, 1]])
    func sumsInput(input: [Int]) throws {
        typealias Machine = SequentialInputSum.Machine
        let start = try Machine.makeMachine(configuration: .init(input: input))

        var stepped = start
        // One `add` for each element, one more `add` to leave the loop, then `record`.
        for _ in 0...input.count { try stepped.send(.add) }
        try stepped.send(.record)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try stepped.send(.add) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try stepped.send(.record) }

        var run = start
        let steps = try run.runToCompletion(maximumSteps: input.count + 2)
        #expect(steps == input.count + 2) // UNCONFIRMED
        #expect(run.snapshot == stepped.snapshot)

        let total = input.reduce(0, +)
        #expect(run.state.total == total)
        #expect(run.state.log == [total])
        #expect(run.state.pending.isEmpty)

        // The algorithm has ended. Another run takes no step.
        #expect(try run.runToCompletion(maximumSteps: 0) == 0) // UNCONFIRMED
        #expect(run.snapshot == stepped.snapshot)
    }

    @Test("two arms that can both run stop the run at their step and keep the state before it")
    func stopsAtTwoArms() throws {
        var machine = try SequentialTwoArmStep.Machine.makeMachine()
        var stepped = machine
        try stepped.send(.prepare)
        #expect(throws: RunToCompletionError.ambiguousStep(location: "fork", enabledActions: ["fork"])) { // UNCONFIRMED
            _ = try machine.runToCompletion(maximumSteps: 10)
        }
        #expect(machine.state.value == 1)
        #expect(machine.snapshot == stepped.snapshot)
        #expect(try stepped.successors(for: .fork).count == 2)
    }

    @Test("a choice over two members stops the run at its step and keeps the state before it")
    func stopsAtTwoMembers() throws {
        var machine = try SequentialTwoMemberChoice.Machine.makeMachine()
        var stepped = machine
        try stepped.send(.prepare)
        #expect(throws: RunToCompletionError.ambiguousStep(location: "pick", enabledActions: ["pick"])) { // UNCONFIRMED
            _ = try machine.runToCompletion(maximumSteps: 10)
        }
        #expect(machine.state.value == 1)
        #expect(machine.snapshot == stepped.snapshot)
        #expect(try stepped.successors(for: .pick).count == 2)
    }

    @Test("a step that cannot run before the end stops the run and keeps the state before it")
    func stopsAtBlockedStep() throws {
        var machine = try SequentialBlockedStep.Machine.makeMachine()
        var stepped = machine
        try stepped.send(.prepare)
        #expect(throws: RunToCompletionError.deadlock(location: "wait")) { // UNCONFIRMED
            _ = try machine.runToCompletion(maximumSteps: 10)
        }
        #expect(machine.state.value == 1)
        #expect(machine.snapshot == stepped.snapshot)
        #expect(try stepped.enabledActions().isEmpty)
    }

    @Test("a run stops at its step limit with the steps it took applied")
    func stopsAtStepLimit() throws {
        typealias Machine = SequentialDoubling.Machine
        let start = try Machine.makeMachine(.init(value: 1, rounds: 0))

        var limited = start
        #expect(throws: RunToCompletionError.stepLimitExceeded(limit: 2, location: "grow")) { // UNCONFIRMED
            _ = try limited.runToCompletion(maximumSteps: 2)
        }
        #expect(limited.state.value == 4)
        #expect(limited.state.rounds == 2)
        var stepped = start
        try stepped.send(.grow)
        try stepped.send(.grow)
        #expect(limited.snapshot == stepped.snapshot)

        // The run continues from where the limit stopped it: one doubling, then the step that leaves the loop.
        #expect(try limited.runToCompletion(maximumSteps: 2) == 2) // UNCONFIRMED
        #expect(limited.state.value == 8)
        #expect(limited.state.rounds == 3)

        var whole = start
        #expect(try whole.runToCompletion(maximumSteps: 4) == 4) // UNCONFIRMED
        #expect(whole.snapshot == limited.snapshot)
    }

    @Test("a run in a cancelled task takes no step")
    func stopsWhenCancelled() async throws {
        typealias Machine = SequentialDoubling.Machine
        let start = try Machine.makeMachine(.init(value: 1, rounds: 0))
        let (cancelled, after) = await Task { () -> (Bool, Machine.Snapshot) in
            withUnsafeCurrentTask { $0?.cancel() }
            var machine = start
            do {
                try machine.runToCompletion(maximumSteps: 10)
                return (false, machine.snapshot)
            } catch is CancellationError {
                return (true, machine.snapshot)
            } catch {
                return (false, machine.snapshot)
            }
        }.value
        #expect(cancelled)
        #expect(after == start.snapshot)

        // A task that is not cancelled runs to the end.
        let finished = await Task { () -> Machine.Snapshot? in
            var machine = start
            guard (try? machine.runToCompletion(maximumSteps: 10)) != nil else { return nil }
            return machine.snapshot
        }.value
        #expect(finished?.state.value == 8)
    }

    @Test("an overflow in a step surfaces as the checked error and keeps the state before that step")
    func surfacesOverflow() throws {
        typealias Machine = SequentialDoubling.Machine
        let half = 2_305_843_009_213_693_952
        var machine = try Machine.makeMachine(.init(value: half, rounds: 0))
        var stepped = machine
        try stepped.send(.grow)
        // UNCONFIRMED: the operands and their order.
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [2 * half, 2 * half])) {
            _ = try machine.runToCompletion(maximumSteps: 10)
        }
        #expect(machine.state.value == 2 * half)
        #expect(machine.state.rounds == 1)
        #expect(machine.snapshot == stepped.snapshot)
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [2 * half, 2 * half])) {
            try stepped.send(.grow)
        }
    }

    @Test("one sequential algorithm can run to completion; processes and control-free models cannot")
    func reportsAvailability() throws {
        let sequential = [
            try emitter(SequentialInputSum.self), try emitter(SequentialDoubling.self),
            try emitter(SequentialTwoArmStep.self), try emitter(SequentialTwoMemberChoice.self),
            try emitter(SequentialBlockedStep.self)
        ]
        for model in sequential {
            #expect(model.executionReport().runToCompletion == .available) // UNCONFIRMED
            #expect(SwiftNativeCompiler.executionReport(for: model.model) == model.executionReport())
        }
        // Two processes each have a control location, so there is no single next step.
        var processes = try emitter(GeneratedAlgorithmCounter.self, in: "GeneratedStateMachineFixtures.swift")
        #expect(processes.executionReport().runToCompletion == .unavailable(.controlLocationPerProcess)) // UNCONFIRMED
        #expect(try !functionNames(&processes).contains("runToCompletion"))
        // An endless loop of one step has no control location.
        let endless = try emitter(GuardedEndlessLoop.self, in: "SequentialLoopControlFixtures.swift")
        #expect(endless.executionReport().runToCompletion == .unavailable(.noControlLocation)) // UNCONFIRMED
        var plain = try emitter(InPlaceSetSteps.self, in: "InPlaceCollectionStepFixtures.swift")
        #expect(plain.executionReport().runToCompletion == .unavailable(.noControlLocation))
        #expect(try !functionNames(&plain).contains("runToCompletion"))

        var sum = try emitter(SequentialInputSum.self)
        let names = try functionNames(&sum)
        // Each step of the sum has one body, which the run calls; the run sends no action.
        #expect(names.contains("runToCompletion") && !names.contains("_runStep"))
        #expect(names.isSuperset(of: ["_step0", "_step1"]))
        // A step with two arms has none. The run sends its action.
        var arms = try emitter(SequentialTwoArmStep.self)
        let armNames = try functionNames(&arms)
        #expect(armNames.contains("runToCompletion") && armNames.contains("_runStep"))
    }

    @Test("the report gives each action's step path")
    func reportsStepPaths() throws {
        let sets = try emitter(InPlaceSetSteps.self, in: "InPlaceCollectionStepFixtures.swift").executionReport()
        #expect(sets.actions.map(\.name) == ["insert", "remove", "removePresent", "insertSum", "rewind"]) // UNCONFIRMED
        for name in ["insert", "remove", "removePresent", "insertSum"] {
            #expect(path(name, in: sets) == .inPlace)
        }
        // A scalar step has one outcome at most, so `send` assigns it to the machine's own state.
        #expect(path("rewind", in: sets) == .straightLine(commitsInPlace: true))

        let arms = try emitter(SequentialTwoArmStep.self).executionReport()
        #expect(path("fork", in: arms) == .tree(.either)) // UNCONFIRMED
        // The terminating step writes the control location twice, so it is on the tree path today.
        #expect(path("Terminating", in: arms) == .tree(.fieldWrittenTwice("pc")))

        // A loop step branches on its condition. It writes scalars, so it builds the next state and assigns it.
        let sum = try emitter(SequentialInputSum.self).executionReport()
        #expect(path("add", in: sum) == .straightLine(commitsInPlace: true))
        #expect(path("record", in: sum) == .inPlace) // UNCONFIRMED

        // A choice has one outcome for each member, so it stays on the successor list.
        let members = try emitter(SequentialTwoMemberChoice.self).executionReport()
        #expect(path("prepare", in: members) == .straightLine(commitsInPlace: true))
        #expect(path("pick", in: members) == .straightLine(commitsInPlace: false))
    }

    @Test("the report gives how the run takes each step: inline over its locals, or through send")
    func reportsRunSteps() throws {
        func run(_ name: String, in report: MachineExecutionReport) -> MachineExecutionReport.RunStep? {
            report.actions.first { $0.name == name }?.run
        }
        let sum = try emitter(SequentialInputSum.self).executionReport()
        // `add` assigns the whole tail. `record` appends to the log in its own buffer.
        #expect(run("add", in: sum) == .inline(changesInPlace: false))
        #expect(run("record", in: sum) == .inline(changesInPlace: true))
        // The run ends at the terminating action's location without taking it.
        #expect(run("Terminating", in: sum) == nil)

        // A step with two outcomes goes through `send`; so does a choice.
        let arms = try emitter(SequentialTwoArmStep.self).executionReport()
        #expect(run("prepare", in: arms) == .inline(changesInPlace: false))
        #expect(run("fork", in: arms) == .send)
        let members = try emitter(SequentialTwoMemberChoice.self).executionReport()
        #expect(run("pick", in: members) == .send)
        let between = try emitter(SequentialSendBetweenInlineSteps.self).executionReport()
        #expect(run("pick", in: between) == .send)
        #expect(run("mark", in: between) == .inline(changesInPlace: true))

        // Writes in the arms of a condition change the collections in their own buffers in the run,
        // while `send` builds the next state as a value.
        let writes = try emitter(ConditionalCollectionWrites.self).executionReport()
        #expect(run("apply", in: writes) == .inline(changesInPlace: true))
        #expect(path("apply", in: writes) == .straightLine(commitsInPlace: true))

        // Without a run, no action has a run step.
        let plain = try emitter(InPlaceSetSteps.self, in: "InPlaceCollectionStepFixtures.swift").executionReport()
        #expect(plain.actions.allSatisfy { $0.run == nil })
    }

    @Test("the step classifier names the first thing that makes a step a tree")
    func namesTreeReasons() throws {
        let model = try emitter(SequentialBlockedStep.self)
        let action = try #require(model.program.behavior.actions.first)
        let value = try #require(model.program.layout.variables.first { $0.declaration.name == "value" }).id
        let binding = BinderID(ordinal: 9_000)
        let literal = CompiledExpression.value(.boolean(true))
        let pass = CompiledActionExpr.guard_(literal)
        // UNCONFIRMED: each reason below was derived by reading the classifier.
        let cases: [(CompiledActionExpr, TreeStepReason)] = [
            (.or(pass, pass), .either),
            (.and(.assign(value, literal), .unchanged(value)), .fieldWrittenTwice("value")),
            (.and(.existsAction(binding, literal, pass), pass), .choiceNotFirst),
            (.and(.assign(value, literal), .existsAction(binding, literal, pass)), .choiceNotFirst),
            (.guard_(.value(.boolean(false))), .constantFalseGuard),
            (.define(binding, literal, .guard_(.boundValue(binding))), .predicateReadsLiteralBinding),
            (.define(binding, literal, .define(binding, literal, pass)), .bindingDefinedTwice)
        ]
        for (body, expected) in cases {
            guard case .tree(let reason) = model.stepShape(for: action, body: body) else {
                Issue.record("expected a tree for \(expected)")
                continue
            }
            #expect(reason == expected)
        }
        guard case .straightLine = model.stepShape(for: action, body: .and(pass, .assign(value, literal))) else {
            Issue.record("expected a straight line")
            return
        }
    }
}
