import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct IndependentAtomicStepTests {
    private var sourceTypes: SourceTypeMetadata {
        .init(enums: [parserTestEnum("Step", cases: ["next": .string("next"), "other": .string("other")])])
    }

    @Test("independent integer overflow retains an earlier write even when a later assignment replaces it")
    func retainsPrecedingWritesOnOverflow() throws {
        let spec = SpecParser.parseSpecClosure(named: "IndependentOverflow", try parseSpecTestClosure("""
        {
            let unread = Var<Int>("unread")
            Variable(unread, 0)
            let total = Var<Int>("total")
            Variable(total, 9223372036854775807)
            Do(Step.next) {
                Assign(unread, to: 7)
                Assign(total, to: total + 1)
                Assign(unread, to: 0)
            }
        }
        """), sourceTypes: sourceTypes)
        try #require(spec.diagnostics.isEmpty)
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let output = try program.renderModule()
        let failures = output.evaluationFailureDeclarations
        try #require(failures.contains { $0.hasPrefix("__SwiftTLAOverflowOperands0 == ") })
        let before = try #require(failures.first { $0.hasPrefix("__SwiftTLAOverflowBefore0 == ") })
        let action = try #require(program.behavior.actions.first)
        guard case .define(let binder, _, _) = action.body else {
            Issue.record("Expected the scheduled write of 7")
            return
        }
        let name = try #require(program.binderNames[binder])
        let seven = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 7>>"#
        #expect(before == "__SwiftTLAOverflowBefore0 == (IF __SwiftTLAOverflowFailure0 THEN (LET \(name) == \(seven) IN <<\(name)>>) ELSE <<>>)")
    }

    @Test("per-instance fairness on a typed independent step retains each action binding")
    func perInstanceFairness() throws {
        let spec = SpecParser.parseSpecClosure(named: "FairIndependentStep", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            let next = Do(Step.next, over: Set<Int>([1, 2])) { member in
                Assign(value, to: member)
            }
            next
            WeakFairness(each: next)
            StrongFairness(each: next)
        }
        """), sourceTypes: sourceTypes)
        #expect(spec.diagnostics.isEmpty)
        #expect(spec.fairness == [.weakFairnessEachAction("next"), .strongFairnessEachAction("next")])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let module = try program.renderModule().renderedModuleSource
        #expect(module.contains("(\\A member \\in"))
        #expect(module.contains(": WF_"))
        #expect(module.contains(": SF_"))
    }

    @Test("anyOf fairness is one obligation over independent actions with different bindings")
    func actionDisjunctionFairness() throws {
        let spec = SpecParser.parseSpecClosure(named: "FairActionDisjunction", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            let next = Do(Step.next) { Assign(value, to: 1) }
            let other = Do(Step.other, over: Set<Int>([1, 2])) { member in
                Assign(value, to: member)
            }
            next
            other
            WeakFairness(anyOf: [next, other])
        }
        """), sourceTypes: sourceTypes)
        #expect(spec.diagnostics.isEmpty)
        #expect(spec.fairness == [.weakFairnessActionGroup(["next", "other"])])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let module = try program.renderModule().renderedModuleSource
        let obligations = module.split(separator: "\n").filter { $0.contains("WF_") }
        #expect(obligations.count == 1)
        #expect(obligations[0].contains("next \\/ "))
        #expect(obligations[0].contains("other"))
        #expect(!obligations[0].contains("\\A "))
    }

    @Test("eachOf fairness gives every member one obligation over the step disjunction")
    func perMemberActionDisjunctionFairness() throws {
        let spec = SpecParser.parseSpecClosure(named: "FairPerMemberDisjunction", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            let next = Do(Step.next, over: Set<Int>([1, 2])) { member in
                Assign(value, to: member)
            }
            let other = Do(Step.other, over: Set<Int>([1, 2])) { member in
                Assign(value, to: member + 1)
            }
            next
            other
            WeakFairness(eachOf: [next, other])
            StrongFairness(eachOf: [next, other])
        }
        """), sourceTypes: sourceTypes)
        #expect(spec.diagnostics.isEmpty)
        #expect(spec.fairness == [
            .weakFairnessEachActionGroup(["next", "other"]),
            .strongFairnessEachActionGroup(["next", "other"])
        ])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let obligations = try program.renderModule().renderedModuleSource
            .split(separator: "\n").filter { $0.contains("WF_") || $0.contains("SF_") }
        #expect(obligations.count == 2)
        for obligation in obligations {
            #expect(obligation.contains("\\A "))
            #expect(obligation.contains("next("))
            #expect(obligation.contains("other("))
            #expect(obligation.contains(" \\/ "))
        }
    }

    @Test("strong anyOf fairness exports one strong disjunction obligation")
    func strongActionDisjunctionFairness() throws {
        let spec = SpecParser.parseSpecClosure(named: "StrongActionDisjunction", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            let next = Do(Step.next) { Assign(value, to: 1) }
            let other = Do(Step.other) { Assign(value, to: 2) }
            next
            other
            StrongFairness(anyOf: [next, other])
        }
        """), sourceTypes: sourceTypes)
        #expect(spec.diagnostics.isEmpty)
        #expect(spec.fairness == [.strongFairnessActionGroup(["next", "other"])])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let obligations = try program.renderModule().renderedModuleSource
            .split(separator: "\n").filter { $0.contains("SF_") }
        #expect(obligations.count == 1)
        #expect(obligations[0].contains("next \\/ other"))
    }

    @Test("fairness groups reject empty, repeated, and unbound independent steps",
        arguments: ["anyOf", "eachOf"], ["[]", "[next, next]", "[next, missing]"])
    func rejectsInvalidActionDisjunction(_ group: String, _ members: String) throws {
        let spec = SpecParser.parseSpecClosure(named: "InvalidFairActionDisjunction", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            let next = Do(Step.next, over: Set<Int>([1, 2])) { member in
                Assign(value, to: member)
            }
            next
            WeakFairness(\(group): \(members))
        }
        """), sourceTypes: sourceTypes)
        #expect(spec.fairness.isEmpty)
        #expect(spec.diagnostics.contains { $0.message ==
            "Fairness \(group) requires a nonempty list of distinct locally bound Do steps." })
    }

    @Test("per-instance fairness rejects a bound legacy action that is not an independent step")
    func rejectsNonStepFairness() throws {
        let spec = SpecParser.parseSpecClosure(named: "NotAnIndependentStep", try parseSpecTestClosure("""
        {
            let count = Var<Int>("count", initial: 0)
            Variable(count)
            let advance = Action("advance") { count.becomes(count + 1) }
            advance
            WeakFairness(each: advance)
        }
        """))
        #expect(spec.fairness.isEmpty)
        #expect(spec.diagnostics.map(\.message) == [
            "Per-instance fairness reference 'advance' is not bound by a local Do declaration."
        ])
    }

    @Test("specification statement macros expand in ordinary and parameterized independent steps")
    func expandsSpecificationMacros() throws {
        let spec = SpecParser.parseSpecClosure(named: "SharedMacro", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            let advance = Macro { Assign(value, to: value + 1) }
            Do(Step.next) { advance(); advance() }
            Do(Step.other, over: Set<Int>([1, 2])) { amount in
                advance()
                Assign(value, to: value + amount)
            }
        }
        """), sourceTypes: sourceTypes)
        #expect(spec.diagnostics.isEmpty)
        #expect(spec.sourceAlgorithms.isEmpty)
        #expect(spec.sourceAtomicSteps.count == 2)
        let compilation = try spec.compile()
        #expect(compilation.layout.variables.map(\.declaration.name) == ["value"])
    }

    @Test("an independent write beside an algorithm leaves the algorithm's control unchanged")
    func independentWriteBesideAlgorithmKeepsControl() throws {
        let value = Var<Int>("value")
        let spec = TLASpec("IndependentWrite") {
            Variable(value, 0)
            Do(TestControlLabel.copy) { Assign(value, to: 3) }
            let control = Algorithm("control") {
                Do(TestControlLabel.advance) { Assign(value, to: 4) }
            }
            control
        }
        let rendered = try spec.compile().renderResolvedProgram()
        let copy = try #require(rendered.actions.first { $0.sourceName == "copy" })
        let clause = try #require(rendered.tlaBundle.tla.split(separator: "\n").first {
            $0.hasPrefix("\(copy.renderedName) == ")
        })
        // UNCONFIRMED: the frame's spelling was read from the removed renderer's output.
        #expect(clause.contains("UNCHANGED pc"))
    }

    @Test("passing an array to a statement macro preserves the checked subscript")
    func macroPreservesArrayAccess() throws {
        func rendered(_ step: String) throws -> String {
            let spec = SpecParser.parseSpecClosure(named: "ReadItem", try parseSpecTestClosure("""
            {
                let items = Var<[Int]>("items")
                Variable(items, [7])
                let value = Var<Int>("value")
                Variable(value, 0)
                \(step)
            }
            """), sourceTypes: sourceTypes)
            return try spec.compile().renderResolvedProgram().tlaBundle.tla
        }
        let direct = try rendered("Do(Step.next) { Assign(value, to: items[2]) }")
        let throughMacro = try rendered("""
            let read = Macro { (source: MacroParameter<[Int]>) in Assign(value, to: source[2]) }
            Do(Step.next) { read(items) }
            """)
        #expect(direct.contains("DOMAIN"))
        #expect(throughMacro == direct)
    }

    @Test("specification statement macros reject mutable declarations, duplicates, and independent control transfers", arguments: [
        "var advance = Macro { Assign(value, to: 1) }\nDo(Step.next) { advance() }",
        "let advance = Macro { Skip() }\nlet advance = Macro { Skip() }",
        "let advance = Macro { Stop() }\nDo(Step.next) { advance() }"
    ])
    func rejectsInvalidSpecificationMacros(_ declarations: String) throws {
        let spec = SpecParser.parseSpecClosure(named: "InvalidMacro", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            \(declarations)
        }
        """), sourceTypes: sourceTypes)
        #expect(!spec.diagnostics.isEmpty)
        #expect(throws: (any Error).self) { try spec.compile() }
    }

    @Test("algorithms inherit specification macros and can shadow them locally", arguments: [false, true])
    func inheritsAndShadowsSpecificationMacros(shadow: Bool) throws {
        let local = shadow ? "let advance = Macro { Assign(value, to: value + 2) }" : ""
        let spec = SpecParser.parseSpecClosure(named: "MacroScope", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            let advance = Macro { Assign(value, to: value + 1) }
            let advanceOriginal = Macro { advance() }
            let nested = Algorithm(label: "Nested") {
                \(local)
                Do(Step.next) { advanceOriginal(); advance() }
            }
            nested
        }
        """), sourceTypes: sourceTypes)
        #expect(spec.diagnostics.isEmpty)
        _ = try spec.compile()
    }

    @Test("bound steps reject mutable bindings and duplicate registration", arguments: [
        "var next = Do(Step.next) { Skip() }\nnext",
        "let next = Do(Step.next) { Skip() }\nnext\nnext"
    ])
    func rejectsInvalidBoundSteps(_ declarations: String) throws {
        let spec = SpecParser.parseSpecClosure(named: "InvalidBoundSteps", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            \(declarations)
        }
        """), sourceTypes: sourceTypes)
        #expect(throws: (any Error).self) { try spec.compile() }
    }

    @Test("top-level steps preserve ordered writes without generated control state")
    func independentExecution() throws {
        let source = try syntaxSource(IndependentAtomicSteps.self, in: "../../Sources/UpstreamParity/ValidationModels/IndependentAtomicSteps.swift")
        #expect(source.sourceAlgorithms.isEmpty)
        #expect(source.sourceAtomicSteps.count == 5)
        let compilation = try source.compile()
        #expect(compilation.layout.variables.map(\.declaration.name) == ["value", "copied"])
        #expect(compilation.layout.actions.map(\.declaration.name) == ["advance", "reset", "choose", "blocked", "rollback"])
        var machine = try IndependentAtomicSteps.Machine.makeMachine()
        #expect(try !machine.isEnabled(.reset))
        #expect(try !machine.isEnabled(.blocked))
        #expect(try !machine.isEnabled(.rollback))
        try machine.send(.advance)
        #expect(machine.state.value == 1 && machine.state.copied == 1)
        try machine.send(.advance)
        #expect(machine.state.value == 2 && machine.state.copied == 2)
        #expect(try !machine.isEnabled(.advance))
        try machine.send(.reset)
        #expect(machine.state.value == 0 && machine.state.copied == 0)
    }

    @Test("native exploration retains all choices, guards, and compiler-owned assertions")
    func completeScenario() throws {
        let scenario = try #require(try IndependentAtomicSteps.Machine.validationScenarios().first)
        let run = try NativeScenarioRun(scenario, maximumStates: 20)
        try run.validateExpectations()
        let graph = try scenario.explore(maximumStates: 20)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 5)
        let initial = try #require(graph.initialStates.first)
        let choices = graph.transitions[initial, default: []].filter { $0.action == .choose }
        #expect(Set(choices.map { $0.target.state.value }) == [1, 2])
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.tlaBundle.tla.contains("__step_assert_advance_0"))
        #expect(!rendered.tlaBundle.tla.contains("Terminating =="))
        let compilation = try syntaxSpecification(IndependentAtomicSteps.self, in: "../../Sources/UpstreamParity/ValidationModels/IndependentAtomicSteps.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let expectedModule = try program.renderModule().renderedModuleSource
        #expect(expectedModule == rendered.tlaBundle.tla)
    }

    @Test("independent steps reject algorithm control transfers at their source", arguments: [
        "Goto(Step.next)", "Stop()", "Return()",
        "If(true) { Stop() }", "With(IntRange(0, through: 1)) { item in Stop() }"
    ])
    func rejectsControlTransfer(_ body: String) throws {
        let spec = SpecParser.parseSpecClosure(named: "Invalid", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            Do(Step.next) { \(body) }
        }
        """), sourceTypes: sourceTypes)
        #expect(!spec.diagnostics.isEmpty)
        #expect(spec.diagnostics.contains { $0.description.contains("require an enclosing Algorithm") })
        #expect(throws: (any Error).self) { try spec.compile() }
    }

    @Test("independent steps reject malformed guards and duplicate labels", arguments: [
        "Do(Step.next, unless: true) { Skip() }",
        "Do(Step.next, when: 1) { Skip() }",
        "Do(Step.next) { Skip() }\nDo(Step.next) { Skip() }"
    ])
    func rejectsInvalidSteps(_ steps: String) throws {
        let spec = SpecParser.parseSpecClosure(named: "Invalid", try parseSpecTestClosure("""
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            \(steps)
        }
        """), sourceTypes: sourceTypes)
        #expect(throws: (any Error).self) {
            let compilation = try spec.compile()
            _ = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
    }
}
