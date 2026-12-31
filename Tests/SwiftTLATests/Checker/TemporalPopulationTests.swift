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
                == "EachRecurs == \\A _process \\in members : []<>(value = _process)")
            #expect(try normalizedMemberDefinition("EachVisits", in: tla)
                == "EachVisits == \\A _process \\in members : <>visited[_process]")
        }
    }

    @Test("a failing member retains a native lasso for the quantified claim")
    func retainsCounterexample() throws {
        let machine = try RecurringPopulation(configuredWith: .init(members: [2]))
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 20)
        let result = try #require(graph.temporalResults[.EachRecurs])
        #expect(result.status == .violated)
        #expect(result.reason == .violatingFairLasso)
        let trace = try #require(result.witness)
        #expect(trace.cycle.first == trace.cycle.last)
        #expect(trace.cycleActions.contains(.toggle(process: 2)))
        #expect(graph.temporalResults[.EachVisits]?.status == .satisfied)
        let conditional = try #require(graph.temporalResults[.EachProgress]?.witness)
        #expect(conditional.prefix.first?.value == 0)
        #expect(conditional.cycle.first == conditional.cycle.last)
        #expect(conditional.cycleActions.contains(.toggle(process: 2)))
    }

    @Test("the TLA+ export writes each quantified temporal property once")
    func exportsAuthoredProperties() throws {
        for scenario in try RecurringPopulation.scenarios() {
            let module = try renderCorpusValidation(scenario).tlaBundle.root.tla
            #expect(module.contains("\nCONSTANT members\n"))
            for name in ["EachRecurs", "EachVisits"] {
                let (definition, _) = try memberQuantifier(name, in: module)
                #expect(module.components(separatedBy: definition).count == 2)
            }
        }
    }
}
