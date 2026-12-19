import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct TemporalPopulationTests {

    @Test("configured temporal members recur independently in generated native checking")
    func checksEachMember() throws {
        for scenario in try RecurringPopulation.scenarios() {
            let graph = try scenario.explore(maximumStates: 20)
            #expect(graph.temporalResults[.EachRecurs]?.status ==
                (scenario.configuration.members.contains(2) ? .violated : .satisfied))
            #expect(graph.temporalResults[.EachVisits]?.status == .satisfied)
            #expect(graph.temporalResults[.EachProgress]?.status ==
                (scenario.configuration.members.contains(2) ? .violated : .satisfied))
            let native = try NativeScenarioRun(scenario, maximumStates: 20)
            try native.validateExpectations()
            let tla = try renderCorpusValidation(scenario).tlaBundle.tla
            #expect(try normalizedMemberDefinition("EachRecurs", in: tla)
                == "EachRecurs == (\\A _process \\in members : []<>(value = _process))")
            #expect(try normalizedMemberDefinition("EachVisits", in: tla)
                == "EachVisits == (\\A _process \\in members : <>visited[_process])")
        }
    }

    @Test("a failing member retains a native lasso for the quantified claim")
    func retainsCounterexample() throws {
        let machine = try RecurringPopulation.Machine.makeMachine(configuration: .init(members: [2]))
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 20)
        let result = try #require(graph.temporalResults[.EachRecurs])
        #expect(result.status == .violated)
        #expect(result.reason == .violatingFairLasso)
        let trace = try #require(result.witness)
        #expect(trace.cycle.first == trace.cycle.last)
        #expect(trace.cycleActions.contains(.toggle(process: 2)))
        #expect(graph.temporalResults[.EachVisits]?.status == .satisfied)
        let conditional = try #require(graph.temporalResults[.EachProgress]?.witness)
        #expect(conditional.prefix.first?.state.value == 0)
        #expect(conditional.cycle.first == conditional.cycle.last)
        #expect(conditional.cycleActions.contains(.toggle(process: 2)))
    }

    @Test("authored PlusCal exports the same quantified temporal properties")
    func exportsAuthoredProperties() throws {
        for scenario in try RecurringPopulation.scenarios() {
            let rendered = try renderCorpusValidation(scenario)
            let plusCal = try rendered.plusCalBundle()
            #expect(plusCal.root.cfg == rendered.tlaBundle.cfg)
            #expect(plusCal.root.tla.contains("CONSTANTS members"))
            for name in ["EachRecurs", "EachVisits"] {
                let (definition, _) = try memberQuantifier(name, in: rendered.tlaBundle.tla)
                #expect(plusCal.root.tla.components(separatedBy: definition).count == 2)
            }
        }
    }

    @Test("temporal specialization preserves binder scope and all predicate references")
    func specializesQuantifier() {
        let property = NamedTemporal(name: "Each", expr: .leadsTo(.variable("target"), .variable("member")),
            bindings: [ActionBinding(name: "member", domain: .variable("population"), generatedSwiftType: "Bool")])
        let specialized = property.substitutingVariables(["population": .setLiteral([.value(.bool(true))]),
            "target": .variable("member")])
        #expect(specialized.bindings[0].name == "member_1")
        #expect(specialized.bindings[0].domain == .setLiteral([.value(.bool(true))]))
        #expect(specialized.expr == .leadsTo(.variable("member"), .variable("member_1")))
    }

    @Test("temporal populations cannot depend on state")
    func rejectsMutablePopulation() {
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [])
        spec.temporalProperties = [.init(name: "Each", expr: .eventually(.value(.bool(true))), bindings: [
            ActionBinding(name: "member", domain: .integerRange(.int(0), .variable("value")), generatedSwiftType: "Int")
        ])]
        #expect(throws: CompilationDiagnostic.self) { try spec.compile() }
    }
}
