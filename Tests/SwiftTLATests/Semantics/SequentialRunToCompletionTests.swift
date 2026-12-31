import ModelRunSupport
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLACompiler

private let fixtures = "SequentialRunToCompletionFixtures.swift"

private func emitter<Model>(_ model: Model.Type, in file: String = fixtures) throws -> SwiftEmitter {
    let source = Parser.parse(source: try String(contentsOf: testSourceFile(file), encoding: .utf8))
    let name = String(describing: model)
    let declaration = try #require(source.statements.compactMap {
        $0.item.as(StructDeclSyntax.self)
    }.first { $0.name.text == name })
    return SwiftEmitter(model: try ModelSourceCompiler.parseForExpansion(declaration).model)
}

/// The names of the functions the machine of `emitter`'s model declares.
private func functionNames(_ emitter: inout SwiftEmitter) throws -> Set<String> {
    Set(try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self)?.name.text })
}

private func runStep(_ name: String, in report: MachineExecutionReport) -> MachineExecutionReport.RunStep? {
    report.actions.first { $0.name == name }?.run
}

struct SequentialRunToCompletionTests {
    @Test("send and checking publish the reached arm's collection write", arguments: [[3, 5], [3, 5, 7]])
    func publishesCapturedCollection(input: [Int]) throws {
        let start = try ConditionalCapturedCollection(configuredWith: .init(input: input))
        var sent = start
        let successors = try start.successors(for: .advance)
        #expect(successors.count == 1)
        let checked = try #require(successors.first)
        try sent.step(.advance)
        #expect(checked.snapshot == sent.snapshot)
        #expect(sent.items == (input.count == 2 ? [3, 5] : [1, 4]))
        #expect(sent.observed == (input.count == 2 ? 3 : 5))
    }

    @Test("a sum over the configured input run to completion equals stepping with send and equals plain Swift",
          arguments: [[Int](), [2], [3, 1, 2, 3, 0, -1], [-1, -1, 3, 3, 3, 2, 0, 1]])
    func sumsInput(input: [Int]) throws {
        typealias Machine = SequentialInputSum
        let start = try Machine(configuredWith: .init(input: input))

        var stepped = start
        // One `add` for each element, one more `add` to leave the loop, then `record`.
        for _ in 0...input.count { try stepped.step(.add) }
        try stepped.step(.record)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process is not at this step")) { try stepped.step(.add) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process is not at this step")) { try stepped.step(.record) }

        var run = start
        let steps = try run.runToCompletion(maximumSteps: input.count + 2)
        #expect(steps == input.count + 2)
        #expect(run.snapshot == stepped.snapshot)

        let total = input.reduce(0, +)
        #expect(run.total == total)
        #expect(run.log == [total])
        #expect(run.pending.isEmpty)

        // The algorithm has ended. Another run takes no step.
        #expect(try run.runToCompletion(maximumSteps: 0) == 0)
        #expect(run.snapshot == stepped.snapshot)
    }

    @Test("two arms that can both run: the run picks one and finishes")
    func picksBetweenTwoArms() throws {
        let start = try SequentialTwoArmStep(configuredWith: .init())
        var stepped = start
        try stepped.step(.prepare)
        let arms = Set(try stepped.successors(for: .fork).map(\.value))
        #expect(arms.count == 2)
        var ends: Set<Int> = []
        for _ in 0..<64 {
            var machine = start
            _ = try machine.runToCompletion(maximumSteps: 10)
            ends.insert(machine.value)
        }
        #expect(ends == arms)
    }

    @Test("a choice over two members: the run picks one and finishes")
    func picksBetweenTwoMembers() throws {
        let start = try SequentialTwoMemberChoice(configuredWith: .init())
        var stepped = start
        try stepped.step(.prepare)
        let members = Set(try stepped.successors(for: .pick).map(\.value))
        #expect(members.count == 2)
        var ends: Set<Int> = []
        for _ in 0..<64 {
            var machine = start
            _ = try machine.runToCompletion(maximumSteps: 10)
            #expect(members.contains(machine.value))
            ends.insert(machine.value)
        }
        #expect(ends == members)
    }

    @Test("a step the run sends with two outcomes picks one: the checker's strict step is the only one that refuses")
    func sentStepPicks() throws {
        let report = try compiledFixture(SequentialPickAfterWrite.self, in: fixtures).executionReport
        #expect(runStep("pick", in: report) == .send)
        let start = try SequentialPickAfterWrite(configuredWith: .init())
        var stepped = start
        try stepped.step(.prepare)
        let outcomes = Set(try stepped.successors(for: .pick).map(\.value))
        #expect(outcomes == [2, 3])
        var strict = stepped
        #expect(throws: GeneratedMachineError.ambiguousAction) { try strict._step(.pick) }
        var ends: Set<Int> = []
        for _ in 0..<64 {
            var machine = start
            #expect(try machine.runToCompletion(maximumSteps: 10) == 2)
            #expect(machine.rounds == 1)
            ends.insert(machine.value)
            var single = stepped
            try single.step(.pick)
            #expect(outcomes.contains(single.value))
        }
        #expect(ends == outcomes)
    }

    @Test("a step that cannot run before the end stops the run and keeps the state before it")
    func stopsAtBlockedStep() throws {
        var machine = try SequentialBlockedStep(configuredWith: .init())
        var stepped = machine
        try stepped.step(.prepare)
        #expect(throws: RunToCompletionError.deadlock(location: "wait")) {
            _ = try machine.runToCompletion(maximumSteps: 10)
        }
        #expect(machine.value == 1)
        #expect(machine.snapshot == stepped.snapshot)
        #expect(try stepped.enabledActions().isEmpty)
    }

    @Test("a run stops at its step limit with the steps it took applied")
    func stopsAtStepLimit() throws {
        typealias Machine = SequentialDoubling
        let start = try Machine(validating: .init(value: 1, rounds: 0))

        var limited = start
        // grow to 2, grow to 4: the run stands at `grow` again when its two steps are used.
        #expect(throws: RunToCompletionError.stepLimitExceeded(limit: 2, location: "grow")) {
            _ = try limited.runToCompletion(maximumSteps: 2)
        }
        #expect(limited.value == 4)
        #expect(limited.rounds == 2)
        var stepped = start
        try stepped.step(.grow)
        try stepped.step(.grow)
        #expect(limited.snapshot == stepped.snapshot)

        // The run continues from where the limit stopped it: one doubling, then the step that leaves the loop.
        #expect(try limited.runToCompletion(maximumSteps: 2) == 2)
        #expect(limited.value == 8)
        #expect(limited.rounds == 3)

        var whole = start
        // Three doublings, then the step that leaves the loop.
        #expect(try whole.runToCompletion(maximumSteps: 4) == 4)
        #expect(whole.snapshot == limited.snapshot)
    }

    @Test("a run in a cancelled task takes no step")
    func stopsWhenCancelled() async throws {
        typealias Machine = SequentialDoubling
        let start = try Machine(validating: .init(value: 1, rounds: 0))
        let (cancelled, after) = await Task { () -> (Bool, Machine.Identity) in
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
        let finished = await Task { () -> Machine.Identity? in
            var machine = start
            guard (try? machine.runToCompletion(maximumSteps: 10)) != nil else { return nil }
            return machine.snapshot
        }.value
        #expect(finished?.value == 8)
    }

    @Test("one sequential algorithm can run to completion; processes and control-free models cannot")
    func reportsAvailability() throws {
        let sequential = [
            try emitter(SequentialInputSum.self), try emitter(SequentialDoubling.self),
            try emitter(SequentialTwoArmStep.self), try emitter(SequentialTwoMemberChoice.self),
            try emitter(SequentialBlockedStep.self)
        ]
        for model in sequential {
            #expect(model.executionReport().runToCompletion == .available)
            #expect(SwiftBackend.executionReport(for: model.model) == model.executionReport())
        }
        // Two processes each have a control location, so there is no single next step.
        var processes = try emitter(GeneratedAlgorithmCounter.self, in: "GeneratedStateMachineFixtures.swift")
        #expect(processes.executionReport().runToCompletion == .unavailable(.controlLocationPerProcess))
        #expect(try !functionNames(&processes).contains("runToCompletion"))
        // An endless loop of one step has no control location.
        let endless = try emitter(GuardedEndlessLoop.self, in: "SequentialLoopControlFixtures.swift")
        #expect(endless.executionReport().runToCompletion == .unavailable(.noControlLocation))
        var plain = try emitter(InPlaceSetSteps.self, in: "InPlaceCollectionStepFixtures.swift")
        #expect(plain.executionReport().runToCompletion == .unavailable(.noControlLocation))
        #expect(try !functionNames(&plain).contains("runToCompletion"))

        var sum = try emitter(SequentialInputSum.self)
        #expect(try functionNames(&sum).contains("runToCompletion"))
    }

    @Test("a step the run takes in place writes the array in its own buffer, at one address from step to step")
    func writesInOwnBuffer() throws {
        typealias Machine = SequentialElementWrites
        func address(_ machine: Machine) -> UnsafeRawPointer? {
            machine.items.withUnsafeBufferPointer { $0.baseAddress.map(UnsafeRawPointer.init) }
        }
        var machine = try Machine(configuredWith: .init(size: 8))
        let start = address(machine)
        // One step for each run. A step on a copy of the state writes a new buffer while the old one still holds
        // the state before the step, so the address would change at the first step.
        for written in 1...8 {
            #expect(throws: RunToCompletionError.stepLimitExceeded(limit: 1, location: "write")) {
                _ = try machine.runToCompletion(maximumSteps: 1)
            }
            #expect(address(machine) == start)
            #expect(Array(machine.items.prefix(written)) == Array(1...written))
        }
        // The step that leaves the loop, then the end.
        #expect(try machine.runToCompletion(maximumSteps: 2) == 1)
        #expect(machine.items == Array(1...8))
        #expect(address(machine) == start)

        let report = try compiledFixture(SequentialElementWrites.self, in: fixtures).executionReport
        #expect(runStep("write", in: report) == .authoredInPlace)
    }

    @Test("a step that says no before it writes runs in place, and the run keeps the state before it")
    func keepsStateBeforeARefusal() throws {
        var machine = try SequentialLateRefusal(configuredWith: .init())
        var stepped = machine
        try stepped.step(.prepare)
        #expect(throws: RunToCompletionError.deadlock(location: "stall")) {
            _ = try machine.runToCompletion(maximumSteps: 10)
        }
        #expect(machine.items == [1])
        #expect(machine.value == 1)
        #expect(machine.snapshot == stepped.snapshot)

        let report = try compiledFixture(SequentialLateRefusal.self, in: fixtures).executionReport
        #expect(runStep("prepare", in: report) == .authoredInPlace)
        #expect(runStep("stall", in: report) == .authoredInPlace)
    }

    @Test("renamed process steps retain their dispatch and continuation in the run")
    func runsRenamedSteps() throws {
        let report = try compiledFixture(SequentialRenamedSteps.self, in: fixtures).executionReport
        #expect(report.runToCompletion == .available)
        #expect(runStep("SeedValue", in: report) == .authoredInPlace)
        #expect(runStep("DeliverValue", in: report) == .authoredInPlace)
        #expect(runStep("CloseValue", in: report) == .authoredInPlace)

        let start = try SequentialRenamedSteps(configuredWith: .init())
        var stepped = start
        var run = start
        try stepped.step(.prime)
        #expect(stepped.value == 2)
        #expect(throws: RunToCompletionError.stepLimitExceeded(limit: 1, location: "DeliverValue")) {
            _ = try run.runToCompletion(maximumSteps: 1)
        }
        #expect(run.snapshot == stepped.snapshot)

        try stepped.step(.publish)
        #expect(stepped.value == 5)
        #expect(throws: RunToCompletionError.stepLimitExceeded(limit: 1, location: "CloseValue")) {
            _ = try run.runToCompletion(maximumSteps: 1)
        }
        #expect(run.snapshot == stepped.snapshot)

        try stepped.step(.seal)
        #expect(stepped.value == 10)
        #expect(try run.runToCompletion(maximumSteps: 1) == 1)
        #expect(run.snapshot == stepped.snapshot)
    }

    @Test("the report of a model of the author's methods says which steps the run takes in place")
    func reportsAuthoredRunSteps() throws {
        // `pick` chooses with `try #oneOf` before it writes: the run takes it in place, trying the next value after a
        // refused one.
        let between = try compiledFixture(SequentialSendBetweenInlineSteps.self, in: fixtures).executionReport
        #expect(runStep("grow", in: between) == .authoredInPlace)
        #expect(runStep("pick", in: between) == .authoredInPlace)
        #expect(runStep("mark", in: between) == .authoredInPlace)
        #expect(runStep("finish", in: between) == .authoredInPlace)
        // `wait` refuses only in its first statement, before it writes.
        let blocked = try compiledFixture(SequentialBlockedStep.self, in: fixtures).executionReport
        #expect(runStep("wait", in: blocked) == .authoredInPlace)
        let arms = try compiledFixture(SequentialTwoArmStep.self, in: fixtures).executionReport
        #expect(runStep("prepare", in: arms) == .authoredInPlace)
        #expect(runStep("fork", in: arms) == .authoredInPlace)

        // Without a run, no action has a run step.
        let plain = try compiledFixture(InPlaceSetSteps.self, in: "InPlaceCollectionStepFixtures.swift").executionReport
        #expect(plain.actions.allSatisfy { $0.run == nil })
    }
}

// A read before the start of the input in the author's method stops the program, as it does in the app.
#if os(macOS) || os(Linux)
extension SequentialRunToCompletionTests {
    @Test("a read before the start of a one-element input stops the process")
    func capturedCollectionReadStops() async {
        expectTrap(.index, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ConditionalCapturedCollection(configuredWith: .init(input: [3]))
            try atTrap { try machine.step(.advance) }
        })
    }

    @Test("an overflow in a step stops the process, whether the run or a step takes it")
    func overflowStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try SequentialDoubling(validating: .init(value: 2_305_843_009_213_693_952, rounds: 0))
            guard machine.rounds == 0, machine.value == 1 << 61 else { return }
            try atTrap { try machine.runToCompletion(maximumSteps: 10) }
        })
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try SequentialDoubling(validating: .init(value: 2_305_843_009_213_693_952, rounds: 0))
            _ = try machine.step(.grow)
            guard machine.rounds == 1, machine.value == 1 << 62 else { return }
            try atTrap { try machine.step(.grow) }
        })
    }
}
#endif
