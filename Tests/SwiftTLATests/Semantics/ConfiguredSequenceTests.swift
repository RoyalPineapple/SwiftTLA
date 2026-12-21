import Testing
@testable import SwiftTLA
import UpstreamParity

struct ConfiguredSequenceTests {
    @Test("Lexical aliases in an action retain configured sequence expressions")
    func algorithmBindings() throws {
        let scenarios = try ConfiguredAlgorithmBindingMachine.scenarios()
        try #require(scenarios.count == 2)
        let reference = try checkedScenario(scenarios[0], in: "ConfiguredSequenceFixtures.swift")
        for scenario in scenarios {
            let machine = try #require(scenario.initialMachines().first)
            let successors = try machine.successors(for: .adopt)
            let expected = Set((1...scenario.configuration.limit).map { Array(repeating: 7, count: $0) })
            #expect(Set(successors.map { $0.state.row }) == expected)
            let graph = try scenario.explore(maximumStates: 10)
            #expect(graph.safetyViolations.isEmpty)
            #expect(Set(graph.transitions.keys.map { $0.state.row }) == expected.union([[]]))
            let rendered = try checkedScenario(scenario, in: "ConfiguredSequenceFixtures.swift")
            #expect(rendered.tlaBundle.tla == reference.tlaBundle.tla)
            #expect(rendered.checkNames == ["Bounded"])
        }
    }

    @Test("configured sequence domains preserve every length and order")
    func completeConfiguredDomains() throws {
        for scenario in try ConfiguredSequenceDomainMachine.scenarios() {
            let members = scenario.configuration.members
            let rows = Set(([[]] + members.map { [$0] } + members.flatMap { a in members.map { [a, $0] } })
                .filter { scenario.configuration.lengths.contains($0.count) })
            let sorted = rows.filter { $0 == $0.sorted() }
            let machines = try scenario.initialMachines()
            #expect(machines.count == rows.count * sorted.count)
            #expect(Set(machines.map { $0.state.row }) == rows)
            #expect(Set(machines.map { $0.state.sorted }) == sorted)
            let graph = try scenario.explore(maximumStates: 500)
            #expect(graph.initialStates == Set(machines.map(\.snapshot)))
            #expect(graph.transitions.count == machines.count)
            #expect(graph.transitions.allSatisfy { source, edges in
                edges.count == 1 && edges[0].target == source && edges[0].action == .stay
            })
            #expect(graph.safetyViolations.isEmpty)
            let rendered = try checkedScenario(scenario, in: "ConfiguredSequenceFixtures.swift")
            #expect(rendered.tlaBundle.tla.contains("SwiftArrays(members, lengths)"))
            #expect(rendered.tlaBundle.tla.contains("SwiftSortedArrays(members, lengths)"))
        }
    }

    @Test("sequence elements retain nominal enum types through generated initial states")
    func preservesNominalElements() throws {
        let scenario = CheckRequest<NominalSequenceMachine.Machine>(
            "nominal", label: "Nominal", configuration: .init(members: [.one, .two], limit: 2), checking: [.Bounded])
        let rows: Set<[NominalSequenceMachine.Choice]> = Set(try scenario.initialMachines().map { $0.state.row })
        #expect(rows == [[], [.one], [.two], [.one, .one], [.one, .two], [.two, .one], [.two, .two]])
        let reference = try checkedScenario(scenario, in: "ConfiguredSequenceFixtures.swift")
        for limit in 0...2 {
            let configuration = NominalSequenceMachine.Configuration(members: [.one, .two], limit: limit)
            let initial = try NominalSequenceMachine.Machine.initialMachines(configuration: configuration)
            #expect(Set(initial.map { $0.state.row }) == rows.filter { $0.count <= limit })
            let request = CheckRequest<NominalSequenceMachine.Machine>("limited", configuration: configuration, checking: [.Bounded])
            let rendered = try checkedScenario(request, in: "ConfiguredSequenceFixtures.swift")
            #expect(rendered.tlaBundle.tla == reference.tlaBundle.tla)
            #expect(rendered.tlaBundle.cfg.contains("CONSTANT limit = \(limit)"))
        }
    }

    @Test("empty member or length domains give no starting state")
    func validatesLengths() throws {
        for (members, lengths): (Set<Int>, Set<Int>) in [([1, 2], []), ([], [1, 2])] {
            let configuration = ConfiguredSequenceDomainMachine.Configuration(members: members, lengths: lengths)
            #expect(try ConfiguredSequenceDomainMachine.Machine.initialMachines(configuration: configuration).isEmpty)
            #expect(throws: GeneratedMachineError.noInitialState) {
                try ConfiguredSequenceDomainMachine.Machine.makeMachine(configuration: configuration)
            }
        }
    }
}
