import SwiftTLACompilerSupport
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Foundation
import ModelRunSupport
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
        var machine = try OrderedCopyModel(configuredWith: .init())
        let initial = machine.snapshot
        let transitionBefore = machine
        try machine.step(.copy)
        let transitionAfter = machine
        #expect(transitionBefore.x == 1)
        #expect(transitionBefore.y == 0)
        #expect(transitionAfter.x == 2)
        #expect(transitionAfter.y == 2)
        let afterCopy = machine.snapshot
        let repeatedBefore = machine
        try machine.step(.repeatWrites)
        #expect(repeatedBefore == transitionAfter)
        #expect(machine.x == 4)
        #expect(machine.y == 2)
        let afterRepeat = machine.snapshot
        let initialMachines = try OrderedCopyModel.initialMachines()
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
        var machine = try EqualWriteReadModel(configuredWith: .init())
        try machine.step(.copy)
        #expect(machine.source == 7 && machine.earlier == 7 && machine.later == 7)

        // The machine runs the author's method, so only the TLA+ export has its own read declarations to check.
        let turn = try CheckedTurn(machine: EqualWriteReadModel.self, in: "OrderedStepFixtures.swift")
        let action = try turn.action("copy")
        let definition = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("\(action) == ") })
        let lets = #/\bLET ([A-Za-z_][A-Za-z_0-9]*) == ([A-Za-z_0-9]+) IN\b/#
        let tlaCaptures = definition.matches(of: lets).map { (name: String($0.1), value: String($0.2)) }
        try #require(tlaCaptures.count == 4)
        #expect(Set(tlaCaptures.map(\.name)).count == 4)
        #expect(tlaCaptures.map(\.value) == ["7", tlaCaptures[0].name, "7", tlaCaptures[2].name])
    }

    @Test("The checked repeated-write module matches normalized generated TLA")
    func renderedRepeatedWriteProofInput() throws {
        let turn = try CheckedTurn(machine: OrderedCopyModel.self, in: "OrderedStepFixtures.swift")
        #expect(try turn.arithmetic("repeatWrites") == [.intAdd, .intAdd])
        #expect(turn.bundle.tla.contains("LET __write"))
        #expect(Int.min <= -2_000_000_000 && 2_000_000_000 <= Int.max)

        // The small model uses ordinary integers. Spell its same start as a difference
        // of two wide literals as well, so the wire format remains covered.
        let source = try String(contentsOf: testSourceFile("OrderedStepFixtures.swift"), encoding: .utf8)
        let wide = source.replacingOccurrences(of: "private(set) var x = 1\n    private(set) var y = 0",
            with: "private(set) var x = 9_223_372_036_854_775_807 - 9_223_372_036_854_775_806\n    private(set) var y = 0")
        try #require(source != wide)
        let result = Gate.check(source: wide, file: "OrderedStepFixtures.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.declarations.first { $0.record.name == "OrderedCopyModel" }).model
        let physicalModule = try ConfiguredInt64.checkingModuleComponents(model.exportedForComparison().tla)
        _ = try #require(physicalModule.wire)
    }

    @Test("A later checked addition exports its failing operands")
    func laterAdditionFailure() throws {
        let turn = try CheckedTurn(machine: OrderedOverflowModel.self, in: "../../Sources/UpstreamParity/ValidationModels/OrderedOverflowModel.swift")
        let failure = try turn.failure("advance")
        let report = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("\(failure) == ") })
        let before = try turn.before("advance")
        #expect(turn.bundle.tla.contains("\(before) == IF __SwiftIntCanAdd(count,"))
        #expect(report.contains("\"integerOverflow.addition\", <<__SwiftIntAdd(count,"))
        #expect(try turn.arithmetic("advance") == [.intAdd, .intAdd])
        #expect(turn.exported.checks.invariants.map(\.text).contains("advance_defined"))
    }

    #if os(macOS) || os(Linux)
    @Test("A nested addition that overflows in the author's turn stops the process")
    func nestedAdditionStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let machine = try NestedAdditionOverflowModel(configuredWith: .init())
            guard machine.count == .max - 1 else { return }
            try atTrap { try machine.successors(for: .advance) }
        })
    }
    #endif

    @Test("Nested checked additions retain the selected failure in both outputs")
    func nestedAdditionFailure() throws {
        let turn = try CheckedTurn(machine: NestedAdditionOverflowModel.self, in: "OrderedStepFixtures.swift")
        let failure = try turn.failure("advance")
        let report = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("\(failure) == ") })
        #expect(try turn.arithmetic("advance") == [.intAdd, .intAdd])
        #expect(report.components(separatedBy: "integerOverflow.addition").count == 3)
        #expect(report.contains("<<__SwiftIntAdd(count,"))
        #expect(turn.exported.checks.invariants.map(\.text).contains("advance_defined"))
    }

    @Test("Choices and following statements read their current branch values")
    func orderedChoice() throws {
        let machine = try OrderedGuardModel(configuredWith: .init())
        let successors = try machine.successors(for: .choose)
        #expect(successors.count == 1)
        let next = try #require(successors.first)
        #expect(next.value == 2)
        #expect(next.copied == 2)
    }

    @Test("Assertions read the value at their position in the step")
    func assertionReadsUpdatedValue() throws {
        let graph = try ReachabilityGraph(
            initialMachines: OrderedAssertionModel.initialMachines(), maximumStates: 4)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 2)
    }

    @Test("A turn's assertion is an invariant of the state the turn starts from, and a false one leaves the turn no successor")
    func assertionInvariantGuardsItsTurn() throws {
        var machine = try #require(try ChosenAssertionModel.initialMachines().first)
        let assertions: Set<ChosenAssertionModel.Property> = [.__pcal_assert_0, .__pcal_assert_1]
        #expect(Set(ChosenAssertionModel.invariantProperties) == assertions)
        #expect(try machine.violatedInvariants(checking: assertions, atLevel: 1).isEmpty)
        try machine.step(.write)
        #expect(machine.value == 1)
        #expect(try machine.violatedInvariants(checking: assertions, atLevel: 2) == [.__pcal_assert_1])
        // The choice of 3 fails the assertion and has no successor; the choice of 2 holds it and keeps its own.
        #expect(try machine.successors(for: .choose).map(\.value) == [3])
    }

    @Test("The selected process assertion lends its successful choice and exact receipt to expansion")
    func processAssertionSharesItsBinding() throws {
        var machine = try ChosenAssertionModel(configuredWith: .init())
        try machine.step(.write)
        let pending = PendingSource(machine)
        let source = try #require(pending.leaf)
        #expect(try machine.violatedInvariants(checking: [.__pcal_assert_0], atLevel: 2, reading: pending.query).isEmpty)
        #expect(source.bindings.withLock { $0.isEmpty })
        #expect(try machine._bindingEnabled(.choose, query: pending.query))
        #expect(try machine.violatedInvariants(checking: [.__pcal_assert_1], atLevel: 2, reading: pending.query) == [.__pcal_assert_1])
        var values: [Int] = []
        try _AuthoredCursor.visit(on: machine, for: .choose, selected: false, resuming: pending.cursor, { _, _ in
            Issue.record("Re-executed a completed binding")
        }, { next, _, choices in
            values.append(next.value)
            #expect(choices.recorded() == RecordedChoice(taken: [0], sizes: [2], values: [.int(2)]))
        })
        #expect(values == [3])
    }

    #if os(macOS) || os(Linux)
    // Each check runs in a child: a machine that ran the author's step into a false Swift assert would stop it.
    @Test("A false assertion in the first turn is reported, and the author's step never runs into it")
    func failingAssertionIsReported() async {
        await #expect(processExitsWith: .success) {
            let result = try ReachabilityGraph.check(initialMachines: FailingAssertionModel.initialMachines(), maximumStates: 2)
            guard case .counterexample(let witness) = result else { preconditionFailure("expected a counterexample") }
            precondition(witness.violations == [.invariant(.__pcal_assert_0)])
            precondition(witness.trace.count == 1)
        }
    }

    @Test("A full check reports the assertion that one choice of a later turn breaks")
    func chosenAssertionIsReported() async {
        await #expect(processExitsWith: .success) {
            let result = try ReachabilityGraph.check(initialMachines: ChosenAssertionModel.initialMachines(), maximumStates: 8)
            guard case .counterexample(let witness) = result else { preconditionFailure("expected a counterexample") }
            precondition(witness.violations == [.invariant(.__pcal_assert_1)])
            precondition(witness.trace.map(\.action) == [nil, .write])
        }
    }
    #endif

    @Test("A procedure call sets its parameter in a frame, and return restores the caller's frame")
    func callSetsParameterFrame() throws {
        let scenario = OrderedCallChecks.complete
        var machine = try #require(try scenario.initialMachines().first)
        let pc = try #require(TLAStateProjection.Token(validating: "position"))
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))
        let parameter = try #require(TLAStateProjection.Token(validating: "parameter0"))
        let start = try machine.formalProjection(of: machine.snapshot)
        #expect(start.value(for: pc) == .string("start"))
        #expect(start.value(for: stack) == .tuple([]))
        try machine.step(.start)
        let entered = try machine.formalProjection(of: machine.snapshot)
        #expect(machine.input == 7 && machine.output == 0)
        #expect(entered.value(for: pc) == .string("enter"))
        #expect(entered.value(for: parameter) == .int(7))
        #expect(entered.value(for: stack) == .tuple([.record([
            "procedure": .string("copy"), "pc": .string("finished"), "parameter0": .int(0)
        ])]))
        #expect(try !machine.isEnabled(.finish))
        let actions = try machine.enabledActions()
        #expect(actions.count == 1)
        let enter = try #require(actions.first)
        #expect(try machine.formalCall(for: enter).name == "enter")
        try machine.step(enter)
        let returned = try machine.formalProjection(of: machine.snapshot)
        #expect(machine.output == 7)
        #expect(returned.value(for: parameter) == .int(0))
        #expect(returned.value(for: stack) == .tuple([]))
        #expect(returned.value(for: pc) == .string("finished"))
        #expect(try machine.enabledActions() == [.finish])
        try machine.step(.finish)
        let stopped = try machine.formalProjection(of: machine.snapshot)
        #expect(stopped.value(for: pc) == .string("Done"))

        let graph = try scenario.explore(maximumStates: 8)
        #expect(graph.transitions.count == 4)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.keys.contains { $0.output == 7 })
        #expect(graph.transitions.keys.allSatisfy { $0.output == 0 || $0.output == 7 })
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
    }

    @Test("A procedure call cannot use a different continuation from the next physical turn")
    func rejectsNonAdjacentProcedureContinuation() throws {
        let source = """
        @TLAModel
        struct BranchingCall {
            private(set) var value = 0
            @Process private static func run() async throws {
                if try await choose() {
                    try await start()
                    try await copy(7)
                } else {
                    try await skip()
                }
                try await finish()
            }
            @Step private func choose() -> Bool { value == 0 }
            @Step private func start() {}
            private mutating func copy(_ input: Int) async { await write(input) }
            @Step private mutating func write(_ input: Int) { value = input }
            @Step private func skip() {}
            @Step private func finish() {}
        }
        """
        let message = "A procedure call must return to the next awaited step in source order."
        let result = Gate.check(source: source, file: "BranchingCall.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message == message })
        do {
            _ = try CompiledModel(source: source, declarationNamed: "BranchingCall")
            Issue.record("Accepted a procedure call that would return to the other branch")
        } catch {
            #expect(String(describing: error).contains(message))
        }
    }

    @Test("Ordinary let captures at its declaration and preserves shadowed values")
    func savedValuesAreStable() throws {
        var machine = try SavedStepValueModel(configuredWith: .init())
        try machine.step(.advance)
        #expect(machine.count == 4)
        #expect(machine.copied == 3)
        let graph = try ReachabilityGraph(
            initialMachines: SavedStepValueModel.initialMachines(), maximumStates: 4)
        #expect(graph.safetyViolations.isEmpty)
    }
}
