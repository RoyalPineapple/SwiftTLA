import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct DictionaryConfigurationTests {
    @Test("The package's formal dictionary representation preserves all starts and the preferred start")
    func preferredFormalDictionaryStart() throws {
        typealias Model = PreferredFormalDictionarySurface
        let starts = try Model.Machine.initialMachines()
        let initialFlags: Model.Flags = [0: true, 2: false]
        #expect(starts.count == 2)
        #expect(Set(starts.map(\.state.value)) == [1, 2])
        #expect(starts.allSatisfy { $0.state.flags == initialFlags })

        var preferred = try Model.Machine.makeMachine()
        #expect(preferred.state == Model.initial)
        try preferred.send(.copyFlag)
        let copied: Model.Flags = preferred.state.flags
        #expect(copied == [0: true, 2: true])
        #expect(preferred.state.value == 2)
    }

    @Test("dictionary bindings preserve typed configuration, generated state, and complete graphs")
    func validatesDictionaryScenarios() throws {
        let scenarios = try ConfiguredDictionaryValues.scenarios()
        #expect(scenarios.count == 4)
        for (index, scenario) in scenarios.enumerated() {
            let run = try NativeScenarioRun(scenario, maximumStates: 10)
            try run.validateExpectations()
            #expect(run.coverage.coversCompleteScenario)
            let exhaustive = try NativeModelRun(scenario.explore(maximumStates: 10), rendered: renderCorpusValidation(scenario))
            #expect(exhaustive.graph.graph.states.count == 1)
            #expect(exhaustive.graph.graph.edges.count == [0, 0, 1, 2][index])
            #expect(exhaustive.checks.properties.values.allSatisfy { $0 == .satisfied })
            for name in ["total", "sameKey", "hasCapacity"] {
                #expect(run.native.checks.properties[name] == (index < 2 ? .unavailable : .satisfied))
            }
            #expect(run.native.graph == (index < 2 ? nil : exhaustive.graph))
            let bundle = try renderCorpusValidation(scenario).tlaBundle
            #expect(bundle.cfg.contains("CONSTANT capacity <- __SwiftTLAParameter1"))
            #expect(bundle.tla.contains("__SwiftTLAParameter1 == ["))
            #expect(bundle.tla.contains(
                #"hasCapacity == ((\E jug \in jugs : (\E amount \in {3, 5} : (contents[jug] = amount))) = (~(Cardinality(jugs) = 0)))"#))
        }
        let configuration = ConfiguredDictionaryValues.Configuration(
            jugs: ["small", "big"], capacity: ["small": 3, "big": 5])
        var machine = try ConfiguredDictionaryValues.Machine.makeMachine(configuration: configuration)
        #expect(machine.state.contents == configuration.capacity)
        try machine.send(.fill(jug: "small"))
        #expect(machine.state.contents == ["small": 3, "big": 5])
    }

    @Test("the dictionary assumption rejects missing keys, extra keys, and invalid values", arguments: [
        ["small": 3], ["small": 3, "big": 5, "extra": 3], ["small": 3, "big": 4]
    ])
    func rejectsInvalidFunctions(_ capacity: [String: Int]) throws {
        let configuration = ConfiguredDictionaryValues.Configuration(jugs: ["small", "big"], capacity: capacity)
        let machine = try ConfiguredDictionaryValues.Machine.makeMachine(configuration: configuration)
        #expect(try !machine.assumptionsHold())
    }

    @Test("dictionary bindings reject duplicate keys, incompatible values, and parameter dependencies", arguments: [
        "[\"small\": 3, \"small\": 5]", "[\"small\": true]", "capacity"
    ])
    func rejectsInvalidLiterals(_ value: String) throws {
        let source = ModelParser.parseSpecClosure(named: "Invalid", try parseSpecTestClosure("""
        { scope in
            let capacity = scope.parameter(as: [String: Int].self,
                in: Functions(from: Set<String>(["small"]), to: Set<Int>([3, 5])))
            let count = Var<Int>("count")
            Variable(count, 0)
            let invalid = Validation(label: "Invalid") { Bind(capacity, to: \(value)) }
            invalid
        }
        """))
        #expect(throws: (any Error).self) {
            let compilation = try source.compile()
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
    }
}
