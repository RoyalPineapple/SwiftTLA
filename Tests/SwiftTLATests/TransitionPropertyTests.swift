import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct TransitionPropertyTests {
    @Test("Typed before and after records share native transitions and preserve fair property outcomes")
    func nativeClaims() throws {
        for (scenario, limit) in zip(try TransitionPropertyClaims.Machine.validationScenarios(), [2, 3]) {
            let run = try NativeScenarioRun(scenario, maximumStates: 20)
            try run.validateExpectations()
            let graph = try scenario.explore(maximumStates: 20)
            #expect(graph.transitions.count == limit + 1)
            for property: TransitionPropertyClaims.Machine.Property in [.increases, .preservesMarker, .composed, .selectedStuttering] {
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
            #expect(bundle.tla.contains("(value)'"))
            #expect(bundle.tla.contains("increases == []["))
            #expect(bundle.tla.contains("]_(value)"))
            #expect(bundle.tla.contains("]_((value).count)"))
            #expect(bundle.tla.contains("preservesParity"))
            #expect(bundle.cfg.contains("PROPERTY"))
        }
    }

    @Test("Typed step constructors retain a structured successor read")
    func retainsStructuredExpression() throws {
        let value = Var<Int>("value")
        let condition: TemporalCondition<Expr<Bool>> = .alwaysStep(on: value) { before, after in after > before }
        #expect(condition.map(\.stateExpr) == .always(.stutteringStep(
            .variable("value"),
            .greaterThan(.nextState(.variable("value")), .variable("value")))))
        let compilation = try canonicalTestSpec(variables: [("value", .value(.int(0)))],
            temporal: [("increases", condition.map(\.stateExpr))]).compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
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

    @Test("Transition-local aliases retain resolved bindings until native emission")
    func resolvesAliasesBeforeStateSelection() throws {
        let specification = canonicalTestSpec(variables: [("value", .value(.int(0)))],
            temporal: [("increases", .always(.letValue("saved", .variable("value"),
                .greaterThan(.nextState(.variable("saved")), .variable("saved")))))])
        let compilation = try specification.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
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
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "Aliases")))
        let source = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(source.contains("nextState.state.value"))
        #expect(!source.contains("CompiledRuntime"))
    }

    @Test("Successor reads hidden behind aliases cannot silently become single primes")
    func rejectsPrimedAliases() throws {
        let specification = canonicalTestSpec(variables: [("value", .value(.int(0)))],
            temporal: [("invalid", .always(.letValue("saved", .nextState(.variable("value")),
                .equal(.nextState(.variable("saved")), .value(.int(0))))))])
        let compilation = try specification.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "PrimedAliases")))
        #expect(throws: CompilationDiagnostic.self) { try emitter.machineMembers() }
    }

    @Test("Malformed step predicates fail compilation", arguments: [
        ".alwaysStep(on: value) { before in before > 0 }",
        ".alwaysStep(on: value) { before, after in 1 }",
        ".alwaysStep(value) { before, after in after > before }"
    ])
    func rejectsMalformedSyntax(_ condition: String) throws {
        let spec = SpecParser.parseSpecClosure(named: "Invalid", try parseSpecTestClosure("""
        { scope in
            let value = Var<Int>("value")
            Variable(value, 0)
            Temporal("claim", \(condition))
            let check = Validation(label: "Check") {}
            check
        }
        """))
        #expect(throws: (any Error).self) {
            let compilation = try spec.compile()
            _ = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
    }
}
