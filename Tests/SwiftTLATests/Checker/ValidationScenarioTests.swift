import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct ValidationScenarioTests {
    @Test("model-owned scenarios derive configuration, complete exploration, and symbolic export")
    func derivesCounterRuns() throws {
        let scenarios = try ConfiguredCounter.scenarios()
        #expect(scenarios.map(\.name) == ["completesAtTwo", "deadlocksAtFour"])
        #expect(scenarios.map(\.displayName) == ["Completes at two", "Deadlocks at four"])
        #expect(scenarios.map { $0.configuration.limit } == [2, 4])
        #expect(try renderCorpusValidation(scenarios[0]).tlaBundle.tla == renderCorpusValidation(scenarios[1]).tlaBundle.tla)
        for scenario in scenarios {
            let graph: ReachabilityGraph<ConfiguredCounter.Machine> = try scenario.explore(maximumStates: 10)
            #expect(Set(scenario.expectations.keys) == Set(ConfiguredCounter.Machine.Property.allCases))
            #expect(scenario.checking.properties == Set(scenario.expectations.keys))
            #expect(scenario.expectations.values.allSatisfy { $0 == .satisfied })
            #expect(graph.transitions.count == scenario.configuration.limit + 1)
            let rendered = try renderCorpusValidation(scenario)
            #expect(rendered.checkNames == Set(scenario.expectations.keys.map { ConfiguredCounter.Machine.formalPropertyNames[$0]! }))
            #expect(rendered.checksDeadlock)
            #expect(graph.deadlockedStates.isEmpty == scenario.configuration.stopAtLimit)
            #expect(scenario.deadlockExpectation == (scenario.configuration.stopAtLimit ? .satisfied : .violated))
            guard case .reached(let witness) = graph.reachabilityResults[.AtLimit] else {
                Issue.record("Missing scenario reachability witness")
                continue
            }
            #expect(try graph.trace(to: witness).count == scenario.configuration.limit + 1)
        }
    }

    @Test("expectations change verdict metadata without changing model predicates")
    func retainsPositiveMeaning() throws {
        let scenario = try #require(ScenarioExpectations.scenarios().first)
        #expect(scenario.expectations == [.Bounded: .satisfied, .BeyondLimit: .violated])
        let graph = try scenario.explore(maximumStates: 3)
        #expect(graph.reachabilityResults[.BeyondLimit] == .unreachable)
        #expect(graph.transitions.count == 3)
        let rendered = try checkedScenario(scenario, in: "ValidationScenarioFixtures.swift")
        #expect(rendered.tlaBundle.tla.contains("BeyondLimit == value > limit"))
        let probe = rendered.violationOperator(for: "BeyondLimit")
        #expect(rendered.tlaBundle.tla.contains("\(probe) == ~BeyondLimit"))
        #expect(rendered.tlaBundle.cfg.contains("INVARIANT \(probe)\n"))
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specificationWithScenario().compile()))
        let binding = try #require(program.behavior.validationScenarios.first?.bindings.values.first)
        #expect(binding.resultType == .int)
        #expect(binding.operation == .value(.integer(2)))
    }

    @Test("A violation expectation selects a property and takes precedence over default satisfaction")
    func normalizesPublicExpectations() throws {
        typealias Scenario = CheckRequest<DecisiveCounter.Machine>
        let registered = try #require(DecisiveCounter.scenarios().first { $0.name == "initialViolation" })
        let selections: [Set<DecisiveCounter.Machine.Property>] = [[], [.belowThree]]
        let propertyName = try #require(DecisiveCounter.Machine.formalPropertyNames[.belowThree])
        let nonnegativeName = try #require(DecisiveCounter.Machine.formalPropertyNames[.nonnegative])
        #expect(registered.expectations == [.belowThree: .violated, .nonnegative: .satisfied])
        #expect(registered.checking.properties == [.belowThree, .nonnegative])
        let registeredOutput = try checkedScenario(registered, in: "DecisiveCheckingFixtures.swift")
        #expect(registeredOutput.checkNames == [propertyName, nonnegativeName])
        let registeredReport = try registered.checkReport(maximumStates: 1)
        #expect(registeredReport.propertyResults[.belowThree]?.observed == .violated)
        #expect(registeredReport.propertyResults[.belowThree]?.expected == .violated)
        for checking in selections {
            let scenario = Scenario("expected", configuration: registered.configuration, checking: checking,
                expectingViolations: [.belowThree], deadlock: nil)
            #expect(scenario.checking.properties == [.belowThree])
            #expect(scenario.expectations == [.belowThree: .violated])
            #expect(!scenario.checking.checkDeadlock && scenario.deadlockExpectation == nil)
            let rendered = try checkedScenario(scenario, in: "DecisiveCheckingFixtures.swift")
            #expect(rendered.checkNames == [propertyName])
            #expect(!rendered.checksDeadlock)
            let report = try scenario.checkReport(maximumStates: 1)
            #expect(report.coverage.stopReason == .counterexample)
            #expect(report.propertyResults[.belowThree]?.observed == .violated)
            #expect(report.propertyResults[.belowThree]?.expected == .violated)
            #expect(report.selectionSummary == .metWithinScope)
        }
        let defaultCheck = Scenario("default", configuration: registered.configuration,
            checking: [.belowThree], deadlock: nil)
        let failed = try defaultCheck.checkReport(maximumStates: 1)
        #expect(failed.propertyResults[.belowThree]?.observed == .violated)
        #expect(failed.propertyResults[.belowThree]?.expected == .satisfied)
        #expect(failed.selectionSummary == .failed)
    }

    @Test("Empty selection and an interrupted selected check report distinct outcomes")
    func keepsExpectationScope() throws {
        typealias Scenario = CheckRequest<DecisiveCounter.Machine>
        let registered = try #require(DecisiveCounter.scenarios().first { $0.name == "exhaustive" })
        let configuration = registered.configuration
        let unselected = Scenario("unselected", configuration: configuration, checking: [], deadlock: nil)
        #expect(unselected.expectations.isEmpty)
        let exhausted = try unselected.checkReport(maximumStates: 3)
        #expect(exhausted.coverage.stopReason == .exhausted)
        #expect(exhausted.selectionSummary == .noRequirements)

        let selected = Scenario("limited", configuration: configuration, checking: [.belowThree], deadlock: nil)
        let limited = try selected.checkReport(maximumStates: 1)
        #expect(limited.coverage.stopReason == .stateLimit)
        #expect(limited.propertyResults[.belowThree]?.observed == nil)
        #expect(limited.propertyResults[.belowThree]?.expected == .satisfied)
        #expect(limited.selectionSummary == .undetermined)
    }

    @Test("scenario bindings reject missing, duplicate, foreign, incompatible, and state-dependent values", arguments: [0, 1, 2, 3, 4])
    func rejectsInvalidBindings(variant: Int) throws {
        var spec = try syntaxSource(ConfiguredCounter.self, in: "../../Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift")
        let limit = try #require(spec.parameters.first { $0.reference.name == "limit" })
        let stop = try #require(spec.parameters.first { $0.reference.name == "stopAtLimit" })
        var bindings: [ValidationBinding] = [
            .init(parameter: limit.reference, value: .int(2)),
            .init(parameter: stop.reference, value: .bool(true))
        ]
        switch variant {
        case 0: bindings.removeLast()
        case 1: bindings.append(bindings[0])
        case 2: bindings[0] = .init(parameter: .init(name: "limit"), value: .value(.int(2)))
        case 3: bindings[0] = .init(parameter: bindings[0].parameter, value: .value(.bool(true)))
        default: bindings[0] = .init(parameter: bindings[0].parameter, value: .variable("value"))
        }
        spec.validationScenarios = [.init(name: "completesAtTwo", bindings: bindings)]
        #expect(throws: CompilationDiagnostic.self) {
            let compilation = try spec.compile()
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
    }

    @Test("scenario expectations require registered property identity and reject duplicate overrides")
    func rejectsInvalidExpectations() throws {
        for foreign in [false, true] {
            var spec = try specificationWithScenario()
            var scenario = try #require(spec.validationScenarios.first)
            let expectation = try #require(scenario.expectations.first)
            if foreign {
                scenario.expectations = [(.init(name: expectation.property.name), .violated)]
            } else { scenario.expectations.append(expectation) }
            spec.validationScenarios = [scenario]
            #expect(throws: CompilationDiagnostic.self) { try spec.compile() }
        }
    }

    @Test("scenario identity includes bindings and expected outcomes")
    func preservesScenarioIdentity() throws {
        let original = try specificationWithScenario()
        var changed = original
        changed.validationScenarios[0].deadlockExpectations = [.satisfied]
        #expect(try original.compile().identity != changed.compile().identity)
    }

    @Test("expectations follow declaration handles after names change")
    func resolvesHandlesWithoutNames() throws {
        var spec = try specificationWithScenario()
        let invariant = try #require(spec.invariants.first)
        let reachable = try #require(spec.reachabilityProperties.first)
        let temporal = Always("OriginalTemporal", true)
        spec.invariants[0] = .init(name: "RenamedInvariant", body: invariant.body, reference: invariant.reference)
        spec.reachabilityProperties[0] = .init(name: "RenamedReachable", body: reachable.body, reference: reachable.reference)
        spec.temporalProperties.append(.init(name: "RenamedTemporal", expr: temporal.expr, bindings: [], reference: temporal.reference))
        spec.validationScenarios[0].expectations = [
            (try #require(invariant.reference), .violated),
            (try #require(reachable.reference), .satisfied),
            (temporal.reference, .violated)
        ]
        let compiled = try spec.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let scenario = try #require(program.behavior.validationScenarios.first)
        #expect(scenario.expectations[try #require(program.behavior.invariants.first).id] == .violated)
        #expect(scenario.expectations[try #require(program.behavior.reachabilityProperties.first).id] == .satisfied)
        #expect(scenario.expectations[try #require(program.behavior.temporalProperties.first).id] == .violated)
    }

    @Test("replacing a registered declaration with a namesake rejects its old handle")
    func rejectsDetachedHandle() throws {
        var spec = try specificationWithScenario()
        let property = try #require(spec.reachabilityProperties.first)
        spec.reachabilityProperties[0] = .init(name: property.name, body: property.body,
            reference: .init(name: property.name))
        #expect(throws: CompilationDiagnostic.self) { try spec.compile() }
    }

    @Test("compilation identity encodes resolved expectation targets, not handle labels or UUIDs")
    func fingerprintsResolvedTargets() throws {
        let parsed = try syntaxSource(ScenarioExpectations.self, in: "ValidationScenarioFixtures.swift")
        #expect(try parsed.compile().identity == syntaxSpecification(ScenarioExpectations.self, in: "ValidationScenarioFixtures.swift").identity)
        let original = try specificationWithScenario()
        var changed = original
        let invariant = try #require(original.invariants.first)
        let reachable = try #require(original.reachabilityProperties.first)
        changed.invariants[0] = .init(name: invariant.name, body: invariant.body, reference: reachable.reference)
        changed.reachabilityProperties[0] = .init(name: reachable.name, body: reachable.body, reference: invariant.reference)
        #expect(try original.compile().identity != changed.compile().identity)
    }

    /// The struct model declares no scenario in the model, so the formal-core tests add the one its builder form
    /// declared: `limit` bound to 2, `BeyondLimit` expected violated, and a deadlock expected.
    private func specificationWithScenario() throws -> TLASpec {
        var spec = try syntaxSource(ScenarioExpectations.self, in: "ValidationScenarioFixtures.swift")
        let limit = try #require(spec.parameters.first { $0.reference.name == "limit" })
        let beyondLimit = try #require(spec.reachabilityProperties.first?.reference)
        var scenario = ValidationDeclaration(name: "expectedUnreachableGoal", displayLabel: "Expected unreachable goal",
            bindings: [.init(parameter: limit.reference, value: .int(2))])
        scenario.expectations = [(beyondLimit, .violated)]
        scenario.deadlockExpectations = [.violated]
        spec.validationScenarios = [scenario]
        return spec
    }
}
