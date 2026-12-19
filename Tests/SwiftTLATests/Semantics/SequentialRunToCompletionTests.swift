import Testing
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLACompiler

private let fixtures = "SequentialRunToCompletionFixtures.swift"

private func emitter<Model>(_ model: Model.Type, in file: String = fixtures) throws -> SwiftEmitter {
    let program = try compiledFixture(model, in: file).program
    return SwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: String(describing: model))))
}

/// The names of the functions the machine of `emitter`'s model declares.
private func functionNames(_ emitter: inout SwiftEmitter) throws -> Set<String> {
    Set(try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self)?.name.text })
}

private func path(_ name: String, in report: MachineExecutionReport) -> MachineExecutionReport.StepPath? {
    report.actions.first { $0.name == name }?.path
}

private func runStep(_ name: String, in report: MachineExecutionReport) -> MachineExecutionReport.RunStep? {
    report.actions.first { $0.name == name }?.run
}

struct SequentialRunToCompletionTests {
    @Test("send and checking publish the reached arm's collection write", arguments: [[3, 5], [3, 5, 7]])
    func publishesCapturedCollection(input: [Int]) throws {
        let start = try ConditionalCapturedCollection.Machine.makeMachine(configuration: .init(input: input))
        var sent = start
        let successors = try start.successors(for: .advance)
        #expect(successors.count == 1)
        let checked = try #require(successors.first)
        try sent.step(.advance)
        #expect(checked.snapshot == sent.snapshot)
        #expect(sent.state.items == (input.count == 2 ? [3, 5] : [1, 4]))
        #expect(sent.state.observed == (input.count == 2 ? 3 : 5))
    }

    @Test("a sum over the configured input run to completion equals stepping with send and equals plain Swift",
          arguments: [[Int](), [2], [3, 1, 2, 3, 0, -1], [-1, -1, 3, 3, 3, 2, 0, 1]])
    func sumsInput(input: [Int]) throws {
        typealias Machine = SequentialInputSum.Machine
        let start = try Machine.makeMachine(configuration: .init(input: input))

        var stepped = start
        // One `add` for each element, one more `add` to leave the loop, then `record`.
        for _ in 0...input.count { try stepped.step(.add) }
        try stepped.step(.record)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try stepped.step(.add) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try stepped.step(.record) }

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
        try stepped.step(.prepare)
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
        try stepped.step(.prepare)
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
        try stepped.step(.prepare)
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
        try stepped.step(.grow)
        try stepped.step(.grow)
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

    @Test("one sequential algorithm can run to completion; processes and control-free models cannot")
    func reportsAvailability() throws {
        let sequential = [
            try emitter(SequentialInputSum.self), try emitter(SequentialDoubling.self),
            try emitter(SequentialTwoArmStep.self), try emitter(SequentialTwoMemberChoice.self),
            try emitter(SequentialBlockedStep.self)
        ]
        for model in sequential {
            #expect(model.executionReport().runToCompletion == .available) // UNCONFIRMED
            #expect(SwiftBackend.executionReport(for: model.model) == model.executionReport())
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
        let sets = try compiledFixture(InPlaceSetSteps.self, in: "InPlaceCollectionStepFixtures.swift").executionReport
        #expect(sets.actions.map(\.name) == ["insert", "remove", "removePresent", "insertSum", "rewind"]) // UNCONFIRMED
        for name in ["insert", "remove", "removePresent", "insertSum"] {
            #expect(path(name, in: sets) == .inPlace)
        }
        // A scalar step has one outcome at most, so `send` assigns it to the machine's own state.
        #expect(path("rewind", in: sets) == .straightLine(commitsInPlace: true))

        let arms = try emitter(SequentialTwoArmStep.self).executionReport()
        // `if try #oneOf([true, false])` chooses a member, then tests it: a choice, not an either. It stays on the successor list.
        #expect(path("fork", in: arms) == .straightLine(commitsInPlace: false))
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

        // `apply` returns the loop's condition, so each arm commits its writes twice: once where the process loops
        // and once where it leaves. Every new collection then has two readers, so no write changes a buffer in place.
        let writes = try emitter(ConditionalCollectionWrites.self).executionReport()
        #expect(run("apply", in: writes) == .inline(changesInPlace: false))
        #expect(path("apply", in: writes) == .straightLine(commitsInPlace: true))

        // Without a run, no action has a run step.
        let plain = try compiledFixture(InPlaceSetSteps.self, in: "InPlaceCollectionStepFixtures.swift").executionReport
        #expect(plain.actions.allSatisfy { $0.run == nil })
    }

    @Test("a step the run takes in place writes the array in its own buffer, at one address from step to step")
    func writesInOwnBuffer() throws {
        typealias Machine = SequentialElementWrites.Machine
        func address(_ machine: Machine) -> UnsafeRawPointer? {
            machine.state.items.withUnsafeBufferPointer { $0.baseAddress.map(UnsafeRawPointer.init) }
        }
        var machine = try Machine.makeMachine(configuration: .init(size: 8))
        let start = address(machine)
        // One step for each run. A step on a copy of the state writes a new buffer while the old one still holds
        // the state before the step, so the address would change at the first step.
        for written in 1...8 {
            #expect(throws: RunToCompletionError.stepLimitExceeded(limit: 1, location: "write")) {
                _ = try machine.runToCompletion(maximumSteps: 1)
            }
            #expect(address(machine) == start)
            #expect(Array(machine.state.items.prefix(written)) == Array(1...written))
        }
        // The step that leaves the loop, then the end.
        #expect(try machine.runToCompletion(maximumSteps: 2) == 1)
        #expect(machine.state.items == Array(1...8))
        #expect(address(machine) == start)

        let report = try compiledFixture(SequentialElementWrites.self, in: fixtures).executionReport
        #expect(runStep("write", in: report) == .authoredInPlace)
    }

    @Test("a step that refuses after it writes runs on a copy, and the run keeps the state before it")
    func keepsStateBeforeLateRefusal() throws {
        var machine = try SequentialLateRefusal.Machine.makeMachine()
        var stepped = machine
        try stepped.step(.prepare)
        #expect(throws: RunToCompletionError.deadlock(location: "stall")) {
            _ = try machine.runToCompletion(maximumSteps: 10)
        }
        #expect(machine.state.items == [1])
        #expect(machine.state.value == 1)
        #expect(machine.snapshot == stepped.snapshot)

        let report = try compiledFixture(SequentialLateRefusal.self, in: fixtures).executionReport
        #expect(runStep("prepare", in: report) == .authoredInPlace)
        #expect(runStep("stall", in: report) == .send)
    }

    @Test("the report of a model of the author's methods says which steps the run takes in place")
    func reportsAuthoredRunSteps() throws {
        // `pick` chooses with `try #oneOf` before it writes, so it can have two outcomes: the run sends it.
        let between = try compiledFixture(SequentialSendBetweenInlineSteps.self, in: fixtures).executionReport
        #expect(runStep("grow", in: between) == .authoredInPlace)
        #expect(runStep("pick", in: between) == .send)
        #expect(runStep("mark", in: between) == .authoredInPlace)
        #expect(runStep("finish", in: between) == .authoredInPlace)
        // `wait` refuses only in its first statement, before it writes.
        let blocked = try compiledFixture(SequentialBlockedStep.self, in: fixtures).executionReport
        #expect(runStep("wait", in: blocked) == .authoredInPlace)
        let arms = try compiledFixture(SequentialTwoArmStep.self, in: fixtures).executionReport
        #expect(runStep("prepare", in: arms) == .authoredInPlace)
        #expect(runStep("fork", in: arms) == .send)
    }

    @Test("the step classifier names the first thing that makes a step a tree")
    func namesTreeReasons() throws {
        let model = try emitter(SequentialBlockedStep.self)
        let value = try #require(model.program.layout.variables.first { $0.declaration.name == "value" }).id
        let binding = BinderID(ordinal: 9_000)
        let literal = IRExpr.value(.boolean(true))
        let pass = IRAction.guard_(literal)
        // UNCONFIRMED: each reason below was derived by reading the classifier.
        let cases: [(IRAction, TreeStepReason)] = [
            (.or(pass, pass), .either),
            (.and(.assign(value, literal), .unchanged(value)), .fieldWrittenTwice("value")),
            (.and(.existsAction(binding, literal, pass), pass), .choiceNotFirst),
            (.and(.assign(value, literal), .existsAction(binding, literal, pass)), .choiceNotFirst),
            (.guard_(.value(.boolean(false))), .constantFalseGuard),
            (.define(.local(binding), literal, .guard_(.boundValue(binding))), .predicateReadsLiteralBinding),
            (.define(.local(binding), literal, .define(.local(binding), literal, pass)), .bindingDefinedTwice)
        ]
        for (body, expected) in cases {
            guard case .tree(let reason) = StepShape.read(body, in: model.program.layout) else {
                Issue.record("expected a tree for \(expected)")
                continue
            }
            #expect(reason == expected)
        }
        guard case .straightLine = StepShape.read(.and(pass, .assign(value, literal)), in: model.program.layout) else {
            Issue.record("expected a straight line")
            return
        }
    }
}

// A read before the start of the input in the author's method stops the program, as it does in the app.
// Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the child.
#if os(macOS) || os(Linux)
extension SequentialRunToCompletionTests {
    @Test("a read before the start of a one-element input stops the process")
    func capturedCollectionReadStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? ConditionalCapturedCollection.Machine.makeMachine(configuration: .init(input: [3]))
            _ = try? machine?.step(.advance)
        }
    }

    @Test("an overflow in a step stops the process, whether the run or a step takes it")
    func overflowStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? SequentialDoubling.Machine.makeMachine(.init(value: 2_305_843_009_213_693_952, rounds: 0))
            _ = try? machine?.runToCompletion(maximumSteps: 10)
        }
        await #expect(processExitsWith: .failure) {
            var machine = try? SequentialDoubling.Machine.makeMachine(.init(value: 2_305_843_009_213_693_952, rounds: 0))
            _ = try? machine?.step(.grow)
            _ = try? machine?.step(.grow)
        }
    }
}
#endif
