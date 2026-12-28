import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct TransitionPropertyTests {
    @Test("Typed before and after records share native transitions and preserve fair property outcomes")
    func nativeClaims() throws {
        for (scenario, limit) in zip(try TransitionPropertyClaims.scenarios(), [2, 3]) {
            let run = try NativeScenarioRun(scenario, maximumStates: 20)
            try run.validateExpectations()
            let graph = try scenario.explore(maximumStates: 20)
            #expect(graph.transitions.count == limit + 1)
            let satisfied: [TransitionPropertyClaims.Machine.Property] = [
                .increases, .preservesMarker, .composed, .reachesLimitFromZero, .selectedStuttering
            ]
            for property in satisfied {
                #expect(graph.temporalResults[property]?.status == .satisfied)
            }
            let failure = try #require(graph.temporalResults[.preservesParity])
            #expect(failure.status == .violated)
            let prefix = try #require(failure.safetyPrefix)
            #expect(failure.witness == nil)
            let counts = prefix.states.map { $0.state.value.count }
            let changesParity = zip(counts, counts.dropFirst()).contains { pair in pair.0 % 2 != pair.1 % 2 }
            #expect(changesParity)
            guard case .violated(let trace) = run.native.checks.properties["preservesParity"] else {
                Issue.record("Expected a transition counterexample")
                continue
            }
            try trace.validate(in: #require(run.native.graph).graph)
            let bundle = try renderCorpusValidation(scenario).tlaBundle
            // The outer stuttering step covers the whole state. The guard inside it
            // skips evaluation when the selected projection is unchanged.
            #expect(bundle.tla.contains("increases == [][IF value = value' THEN TRUE "
                + "ELSE SwiftDiv(1, (value').count - value.count) > 0 /\\ (value').count > value.count]_value\n"))
            #expect(bundle.tla.contains("preservesParity == [][IF value.count = value.count' THEN TRUE "
                + "ELSE SwiftRem(value.count, 2) = SwiftRem(value.count', 2)]_value\n"))
            #expect(bundle.tla.contains("selectedStuttering == [][IF value.marker = value.marker' THEN TRUE "
                + "ELSE value.marker /= value.marker']_value\n"))
            #expect(bundle.cfg.contains("PROPERTY preservesParity\n"))
        }
    }

    @Test("A step predicate retains a structured successor read")
    func retainsStructuredExpression() throws {
        let condition: TemporalCondition<StateExpr> = .always(.stutteringStep(
            .variable("value"),
            .greaterThan(.nextState(.variable("value")), .variable("value"))))
        let compilation = try canonicalTestSpec(variables: [("value", .value(.int(0)))],
            temporal: [("increases", condition)]).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        guard case .always(let query) = program.behavior.temporalProperties[0].expression else {
            Issue.record("Expected an always predicate")
            return
        }
        #expect(query.expression.operation == .stutteringStep)
        #expect(query.expression.resultType == .bool)
        #expect(query.expression.children[0].resultType == .int)
        #expect(query.expression.children[0].operation == query.expression.children[1].children[1].operation)
    }

    @Test("Successor reads outside transition predicates and nested primes fail during lowering")
    func rejectsInvalidContexts() throws {
        let next = StateExpr.nextState(.variable("value"))
        let specifications = [
            canonicalTestSpec(variables: [("value", .value(.int(0)))],
                invariants: [("invalid", .equal(next, .value(.int(0))))]),
            canonicalTestSpec(variables: [("value", .value(.int(0)))],
                temporal: [("invalid", .eventually(.equal(next, .value(.int(0)))))]),
            canonicalTestSpec(variables: [("value", .value(.int(0)))],
                temporal: [("invalid", .always(.equal(.nextState(next), .value(.int(0)))))])
        ]
        for spec in specifications {
            #expect(throws: CompilationDiagnostic.self) { try spec.compile() }
        }
    }

    @Test("Transition-local aliases retain resolved bindings in the typed program")
    func resolvesAliasesBeforeStateSelection() throws {
        let specification = canonicalTestSpec(variables: [("value", .value(.int(0)))],
            temporal: [("increases", .always(.letValue("saved", .variable("value"),
                .greaterThan(.nextState(.variable("saved")), .variable("saved")))))])
        let compilation = try specification.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        guard case .always(let query) = program.behavior.temporalProperties[0].expression else {
            Issue.record("Expected a resolved always predicate")
            return
        }
        guard case .letValue(let binding, false) = query.expression.operation else {
            Issue.record("Expected the resolved alias binding")
            return
        }
        let comparison = query.expression.children[1]
        #expect(comparison.operation == .greaterThan)
        let next = comparison.children[0]
        #expect(next.operation == .nextState)
        #expect(next.resultType == .int)
        #expect(next.children[0].operation == comparison.children[1].operation)
        #expect(next.children[0].operation == .boundValue(binding))
    }

    @Test("Malformed step predicates fail compilation", arguments: [
        (".alwaysStep(on: value) { before in before > 0 }", "Write one temporal formula"),
        (".alwaysStep(on: value) { before, after in 1 }", "incompatible shapes Bool and Int"),
        (".alwaysStep(value) { before, after in after > before }", "Write one temporal formula")
    ])
    func rejectsMalformedSyntax(_ condition: String, reason: String) throws {
        #expect {
            _ = try CompiledModel(source: """
                @TLAModel
                struct Invalid {
                    private(set) var value = 0
                    @Action mutating func tick() { value += 1 }
                    @Temporal var claim: TemporalProperty { \(condition) }
                }
                """, declarationNamed: "Invalid")
        } throws: { error in
            String(describing: error).contains(reason)
        }
    }

    /// The message a model's rejection carries, or nil when the model compiles.
    private func rejection(_ temporal: String) -> String? {
        do {
            _ = try CompiledModel(source: """
                @TLAModel
                struct Invalid {
                    private(set) var value = 0
                    @Action mutating func tick() { value += 1 }
                    @Temporal var claim: TemporalProperty { \(temporal) }
                }
                """, declarationNamed: "Invalid")
            return nil
        } catch {
            return String(describing: error)
        }
    }

    @Test("A temporal formula whose temporal words depend on the state is rejected in plain English")
    func rejectsStateDependentShape() {
        let message = rejection("if value == 0 { .eventually(value == 1) } else { .always(value > 0) }")
        #expect(message?.contains("Its temporal words cannot depend on the state") == true)
    }

    @Test("A temporal property cannot read lastOutputs, which has no value on a whole behavior")
    func rejectsBehaviorlessWords() {
        let message = rejection(".always(lastOutputs == [.ping])")
        #expect(message?.contains("cannot read `lastOutputs`") == true)
    }
}
