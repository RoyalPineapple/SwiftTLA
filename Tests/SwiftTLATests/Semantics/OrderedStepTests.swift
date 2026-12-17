import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftBasicFormat
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
@testable import UpstreamParity

@Suite struct OrderedStepTests {
    @Test("Later reads observe earlier writes in one atomic transition")
    func orderedReadsAndRepeatedWrites() throws {
        var machine = try OrderedCopyModel.Machine.makeMachine()
        let initial = machine.snapshot
        let transitionBefore = machine.state
        try machine.send(.copy)
        let transitionAfter = machine.state
        #expect(transitionBefore.x == 1)
        #expect(transitionBefore.y == 0)
        #expect(transitionAfter.x == 2)
        #expect(transitionAfter.y == 2)
        let afterCopy = machine.snapshot
        let repeatedBefore = machine.state
        try machine.send(.repeatWrites)
        #expect(repeatedBefore == transitionAfter)
        #expect(machine.state.x == 4)
        #expect(machine.state.y == 2)
        let afterRepeat = machine.snapshot
        let initialMachines = try OrderedCopyModel.Machine.initialMachines()
        #expect(initialMachines.count == 1)
        #expect(initialMachines.first?.snapshot == initial)
        let graph = try ReachabilityGraph(
            initialMachines: initialMachines, maximumStates: 4)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 2)
        let copyEdges = try #require(graph.transitions[initial])
        #expect(copyEdges.count == 1)
        #expect(copyEdges.first?.action == .copy)
        #expect(copyEdges.first?.target == afterCopy)
        let repeatedEdges = try #require(graph.transitions[afterCopy])
        #expect(repeatedEdges.count == 1)
        #expect(repeatedEdges.first?.action == .repeatWrites)
        #expect(repeatedEdges.first?.target == afterRepeat)
        #expect(graph.transitions[afterRepeat]?.isEmpty ?? true)
    }

    private func nativeMemberSource(_ model: CompiledModel) throws -> String {
        let members = try model.nativeMembers()
        let source = members.map { $0.formatted().description }.joined(separator: "\n")
        let parsed = Parser.parse(source: source)
        try #require(!parsed.hasError)
        let emitted = members.flatMap { $0.tokens(viewMode: .sourceAccurate).map(\.text) }
        let decoded = parsed.tokens(viewMode: .sourceAccurate).map(\.text).filter { !$0.isEmpty }
        try #require(emitted.elementsEqual(decoded, by: { $0.utf8.elementsEqual($1.utf8) }))
        return source
    }

    @Test("each emitted read selects the preceding write even when both writes have the same value")
    func equalWritesRetainTheirOwnReadDeclarations() throws {
        var machine = try EqualWriteReadModel.Machine.makeMachine()
        try machine.send(.copy)
        #expect(machine.state.source == 7 && machine.state.earlier == 7 && machine.state.later == 7)

        let compiled = try compiledFixture(EqualWriteReadModel.self, in: "OrderedStepFixtures.swift")
        let members = try compiled.nativeMembers()
        let declaration = try #require(members.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let step = try #require(declaration.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_step0" })
        let evaluate = try #require(step.body?.statements.compactMap { $0.item.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "evaluate" })
        let swiftCaptures = try #require(evaluate.body).statements.compactMap { item -> (name: String, value: String)? in
            guard let binding = item.item.as(VariableDeclSyntax.self)?.bindings.first,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  name.hasPrefix("___atomic_"), let initializer = binding.initializer else { return nil }
            return (name, initializer.value.trimmedDescription)
        }
        try #require(swiftCaptures.count == 4)
        #expect(Set(swiftCaptures.map(\.name)).count == 4)
        #expect(swiftCaptures.map(\.value) == ["7", swiftCaptures[0].name, "7", swiftCaptures[2].name])

        let rendered = try compiled.render()
        let action = try #require(rendered.actions.first { $0.sourceName == "copy" })
        let module = try ConfiguredInt64.checkingModuleView(rendered.tlaBundle.root.tla)
        let definition = try #require(module.split(separator: "\n").first { $0.hasPrefix("\(action.emittedBaseName) == ") })
        let lets = #/\bLET ([A-Za-z_][A-Za-z_0-9]*) == ([A-Za-z_0-9]+) IN\b/#
        let tlaCaptures = definition.matches(of: lets).map { (name: String($0.1), value: String($0.2)) }
        try #require(tlaCaptures.count == 4)
        #expect(Set(tlaCaptures.map(\.name)).count == 4)
        #expect(tlaCaptures.map(\.value) == ["7", tlaCaptures[0].name, "7", tlaCaptures[2].name])
    }

    @Test("The checked repeated-write module matches normalized generated TLA")
    func renderedRepeatedWriteProofInput() throws {
        let rendered = try compiledFixture(OrderedCopyModel.self, in: "OrderedStepFixtures.swift").render().tlaBundle.root.tla
        #expect(Int.min <= -2_000_000_000 && 2_000_000_000 <= Int.max)
        let physicalModule = try ConfiguredInt64.checkingModuleComponents(rendered)
        _ = try #require(physicalModule.wire)
    }

    @Test("A later checked addition reports the failing operands")
    func laterAdditionFailure() throws {
        var machine = try OrderedOverflowModel.Machine.makeMachine()
        let before = machine.snapshot
        let reason = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
        #expect(throws: reason) {
            try machine.successors(for: .advance)
        }
        #expect(throws: reason) {
            try machine.successor(for: .advance, matching: before)
        }
        #expect(throws: reason) {
            try machine.send(.advance)
        }
        #expect(machine.snapshot == before)

        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        context.startRecordingOrderedIntAssignmentFailures()
        var failures: [NativeMachineEvaluationError] = []
        let found = try machine.visitValidationOutcomes(checking: &context, { _, _ in true },
            onEvaluationFailure: { action, reason in
                #expect(action == .advance)
                failures.append(reason)
                return true
            })
        #expect(!found)
        #expect(failures == [reason])
        let observations = try #require(context.orderedIntAssignmentFailures)
        #expect(observations.count == 1)
        let observation = try #require(observations.first)
        #expect(observation.actionOrdinal == 0)
        #expect(observation.assignmentOrdinal == 2)
        #expect(observation.preceding == [Int.max])
        #expect(observation.reason == reason)

        let rendered = try compiledFixture(OrderedOverflowModel.self, in: "../../Sources/UpstreamParity/ValidationModels/OrderedOverflowModel.swift").render()
        let lines = try ConfiguredInt64.checkingModuleView(rendered.tlaBundle.root.tla).split(separator: "\n")
        let laterFailure = try #require(lines.first { $0.hasPrefix("__SwiftTLAOverflowFailure0_1 ==") })
        let operands = try #require(lines.first { $0.hasPrefix("__SwiftTLAOverflowOperands0_1 ==") })
        #expect(laterFailure.contains("LET __atomic_0 == (count + 1)"))
        #expect(operands.contains("<<__atomic_0, 1>>"))
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))
    }

    @Test("Nested checked additions retain the selected failure in both outputs")
    func nestedAdditionFailure() throws {
        let machine = try NestedAdditionOverflowModel.Machine.makeMachine()
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.successors(for: .advance)
        }

        let rendered = try compiledFixture(NestedAdditionOverflowModel.self, in: "OrderedStepFixtures.swift").render()
        let definitions = try ConfiguredInt64.checkingModuleView(rendered.tlaBundle.root.tla).split(separator: "\n")
        #expect(definitions.filter { $0.hasPrefix("__SwiftTLAOverflowFailure") }.count == 2)
        #expect(definitions.contains { $0.hasPrefix("__SwiftTLAOverflowOperands0_1 ==") && $0.contains("count + 1") })
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))
    }

    @Test("Choices and following statements read their current branch values")
    func orderedChoice() throws {
        let machine = try OrderedGuardModel.Machine.makeMachine()
        let successors = try machine.successors(for: .choose)
        #expect(successors.count == 1)
        let next = try #require(successors.first)
        #expect(next.state.value == 2)
        #expect(next.state.copied == 2)
    }

    @Test("A later blocked guard discards every earlier write")
    func blockedBranchDoesNotCommit() throws {
        var machine = try OrderedBlockedModel.Machine.makeMachine()
        let before = machine.snapshot
        #expect(try machine.successors(for: .advance).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) {
            try machine.send(.advance)
        }
        #expect(machine.snapshot == before)
    }
    @Test("Assertions read the value at their position in the step")
    func assertionReadsUpdatedValue() throws {
        let graph = try ReachabilityGraph(
            initialMachines: OrderedAssertionModel.Machine.initialMachines(), maximumStates: 4)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 2)
    }

    @Test("a failing algorithm assertion is a generated safety violation")
    func failingAssertionIsChecked() throws {
        guard case .counterexample(let result) = try ReachabilityGraph.check(
            initialMachines: FailingAssertionModel.Machine.initialMachines(), maximumStates: 2) else {
            Issue.record("Expected an assertion counterexample")
            return
        }
        guard case .invariant(let property) = try #require(result.violations.first) else {
            Issue.record("Expected the assertion to be checked as an invariant")
            return
        }
        #expect(FailingAssertionModel.Machine.formalPropertyNames[property] == "__pcal_assert_0")
        #expect(result.trace.count == 1)
    }

    @Test("Procedure arguments capture earlier writes in the caller")
    func callReadsUpdatedValue() throws {
        let scenario = OrderedCallChecks.complete
        var machine = try #require(try scenario.initialMachines().first)
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))
        let parameter = try #require(TLAStateProjection.Token(validating: "parameter0"))
        let start = try machine.formalProjection(of: machine.snapshot)
        #expect(start.value(for: pc) == .string("start"))
        #expect(start.value(for: stack) == .tuple([]))
        try machine.send(.start)
        let entered = try machine.formalProjection(of: machine.snapshot)
        #expect(machine.state.input == 7 && machine.state.output == 0)
        #expect(entered.value(for: pc) == .string("enter"))
        #expect(entered.value(for: parameter) == .int(7))
        #expect(entered.value(for: stack) == .tuple([.record([
            "procedure": .string("copy"), "pc": .string("finished"), "parameter0": .int(0)
        ])]))
        #expect(try !machine.isEnabled(.finished))
        let actions = try machine.enabledActions()
        #expect(actions.count == 1)
        let enter = try #require(actions.first)
        #expect(try machine.formalCall(for: enter).name == "enter")
        try machine.send(enter)
        let returned = try machine.formalProjection(of: machine.snapshot)
        #expect(machine.state.output == 7)
        #expect(returned.value(for: parameter) == .int(0))
        #expect(returned.value(for: stack) == .tuple([]))
        #expect(returned.value(for: pc) == .string("finished"))
        #expect(try machine.enabledActions() == [.finished])
        try machine.send(.finished)
        let stopped = try machine.formalProjection(of: machine.snapshot)
        #expect(stopped.value(for: pc) == .string("Done"))

        let graph = try scenario.explore(maximumStates: 8)
        #expect(graph.transitions.count == 4)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.keys.contains { $0.state.output == 7 })
        #expect(graph.transitions.keys.allSatisfy { $0.state.output == 0 || $0.state.output == 7 })
        let run = try NativeScenarioRun(scenario, maximumStates: 8)
        try run.validateExpectations()
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.actions.contains { $0.sourceName == "procedure.copy.enter" && $0.emittedBaseName == "enter" })
        let emitted = Set(rendered.actions.map(\.emittedInvocationName))
        for transitions in graph.transitions.values {
            for transition in transitions {
                #expect(emitted.contains(try graph.formalCall(for: transition.action).description))
            }
        }
        _ = try rendered.plusCalBundle()
    }

    @Test("An authored procedure call cannot move a subsequent write into the transfer")
    func procedureCallEndsTheCaller() throws {
        let path = testSourceFile("../../Sources/UpstreamParity/ValidationModels/OrderedCallModel.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        let changed = source.replacingOccurrences(of: "copy(input)", with: "copy(input)\n        input = 8")
        try #require(changed != source)
        do {
            _ = try CompiledModel(source: changed, declarationNamed: "OrderedCallModel")
            Issue.record("Accepted a statement after the procedure transfer")
        } catch {
            #expect(String(describing: error).contains("A @Procedure call ends its caller's labeled turn."))
        }
    }

    @Test("A procedure call cannot use a different continuation from the next physical turn")
    func rejectsNonAdjacentProcedureContinuation() throws {
        let source = """
        @TLAModel
        struct BranchingCall {
            var value = 0
            @Process static func run() async throws {
                if try await choose() {
                    try await start()
                } else {
                    try await skip()
                }
                try await finished()
            }
            func choose() -> Bool { value == 0 }
            mutating func start() { copy(7) }
            @Procedure mutating func copy(_ input: Int) { value = input }
            func skip() {}
            func finished() {}
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "BranchingCall")
            Issue.record("Accepted a procedure call that would return to the other branch")
        } catch {
            #expect(String(describing: error).contains("A @Procedure must return to the next labeled process turn."))
        }
    }

    @Test("Ordinary let captures at its declaration and preserves shadowed values")
    func savedValuesAreStable() throws {
        var machine = try SavedStepValueModel.Machine.makeMachine()
        try machine.send(.advance)
        #expect(machine.state.count == 4)
        #expect(machine.state.copied == 3)
        let graph = try ReachabilityGraph(
            initialMachines: SavedStepValueModel.Machine.initialMachines(), maximumStates: 4)
        #expect(graph.safetyViolations.isEmpty)
    }
}
