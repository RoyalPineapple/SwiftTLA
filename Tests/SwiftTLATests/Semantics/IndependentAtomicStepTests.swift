import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct IndependentAtomicStepTests {
    private var sourceTypes: SourceTypeMetadata {
        .init(enums: [parserTestEnum("Step", cases: ["next": .string("next"), "other": .string("other")])])
    }

    /// The model named `name` in `source`, read as the macro reads it.
    private func model(_ name: String, _ source: String) throws -> CompiledModel {
        try CompiledModel(source: source, declarationNamed: name)
    }

    @Test("independent integer overflow retains an earlier write even when a later assignment replaces it")
    func retainsPrecedingWritesOnOverflow() throws {
        let program = try model("IndependentOverflow", """
            @TLAModel
            struct IndependentOverflow {
                private(set) var unread: Int = 0
                private(set) var total: Int = 9223372036854775807

                @Action mutating func next() {
                    unread = 7
                    total = total + 1
                    unread = 0
                }
            }
            """).program
        let output = try program.renderModule()
        let failures = output.evaluationFailureDeclarations
        try #require(failures.contains { $0.hasPrefix("__SwiftTLAOverflowOperands0 == ") })
        let before = try #require(failures.first { $0.hasPrefix("__SwiftTLAOverflowBefore0 == ") })
        let action = try #require(program.behavior.actions.first)
        guard case .define(.write(let binder, _, _), _, _) = action.body else {
            Issue.record("Expected the scheduled write of 7")
            return
        }
        let name = try #require(program.binderNames[binder])
        let seven = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 7>>"#
        #expect(before == "__SwiftTLAOverflowBefore0 == (IF __SwiftTLAOverflowFailure0 THEN (LET \(name) == \(seven) IN <<\(name)>>) ELSE <<>>)")
    }

    @Test("per-instance fairness on typed independent steps retains each action binding")
    func perInstanceFairness() throws {
        let compiled = try model("FairIndependentStep", """
            @TLAModel
            struct FairIndependentStep {
                private(set) var value: Int = 0

                @Fair(.each) @Action mutating func next(@In(Set<Int>([1, 2])) member: Int) {
                    value = member
                }

                @Fair(.strong, .each) @Action mutating func other(@In(Set<Int>([1, 2])) member: Int) {
                    value = member
                }
            }
            """)
        #expect(compiled.parsedSpecification.fairness == [.weakFairnessEachAction("next"), .strongFairnessEachAction("other")])
        let module = try compiled.program.renderModule().renderedModuleSource
        #expect(module.contains("(\\A member \\in"))
        #expect(module.contains(": WF_"))
        #expect(module.contains(": SF_"))
    }

    @Test("anyOf fairness is one obligation over independent actions with different bindings")
    func actionDisjunctionFairness() throws {
        let spec = ModelParser.parseSpecClosure(named: "FairActionDisjunction", try parseSpecTestClosure("""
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
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let module = try program.renderModule().renderedModuleSource
        let obligations = module.split(separator: "\n").filter { $0.contains("WF_") }
        #expect(obligations.count == 1)
        #expect(obligations[0].contains("next \\/ "))
        #expect(obligations[0].contains("other"))
        #expect(!obligations[0].contains("\\A "))
    }

    @Test("a fairness rule for each member gives every member one obligation over the step disjunction")
    func perMemberActionDisjunctionFairness() throws {
        let program = try model("FairPerMemberDisjunction", """
            @TLAModel
            struct FairPerMemberDisjunction {
                private(set) var value: Int = 0

                @Action mutating func next(@In(Set<Int>([1, 2])) member: Int) {
                    value = member
                }

                @Action mutating func other(@In(Set<Int>([1, 2])) member: Int) {
                    value = member + 1
                }

                @Fairness func weakProgress(@In(Set<Int>([1, 2])) member: Int) -> FairnessRule<Action> {
                    .weak(anyOf: [.next(member: member), .other(member: member)])
                }

                @Fairness func strongProgress(@In(Set<Int>([1, 2])) member: Int) -> FairnessRule<Action> {
                    .strong(anyOf: [.next(member: member), .other(member: member)])
                }
            }
            """).program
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
        let compiled = try model("StrongActionDisjunction", """
            @TLAModel
            struct StrongActionDisjunction {
                private(set) var value: Int = 0

                @Action mutating func next() { value = 1 }

                @Action mutating func other() { value = 2 }

                @Fairness var progress: FairnessRule<Action> { .strong(anyOf: [.next, .other]) }
            }
            """)
        #expect(compiled.parsedSpecification.fairness == [.strongFairnessActionGroup(["next", "other"])])
        let program = compiled.program
        let obligations = try program.renderModule().renderedModuleSource
            .split(separator: "\n").filter { $0.contains("SF_") }
        #expect(obligations.count == 1)
        #expect(obligations[0].contains("next \\/ other"))
    }

    @Test("top-level steps preserve ordered writes without generated control state")
    func independentExecution() throws {
        let source = try syntaxSource(IndependentAtomicSteps.self, in: "../../Sources/UpstreamParity/ValidationModels/IndependentAtomicSteps.swift")
        #expect(source.sourceAlgorithms.isEmpty)
        #expect(source.sourceAtomicSteps.count == 5)
        let compilation = try source.compile()
        #expect(compilation.layout.variables.map(\.declaration.name) == ["value", "copied"])
        #expect(compilation.semantics.behavior.actions.map(\.declaration.name) == ["advance", "reset", "choose", "blocked", "rollback"])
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
        let scenario = try #require(IndependentAtomicSteps.scenarios().first)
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
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let expectedModule = try program.renderModule().renderedModuleSource
        #expect(expectedModule == rendered.tlaBundle.tla)
    }
}
