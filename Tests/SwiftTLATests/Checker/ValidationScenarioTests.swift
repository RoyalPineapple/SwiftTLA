import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@_spi(Checking) @testable import SwiftTLA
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
}
