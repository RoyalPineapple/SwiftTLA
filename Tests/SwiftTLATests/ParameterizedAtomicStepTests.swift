import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct ParameterizedAtomicStepTests {
    @Test("literal action domains retain empty-set types and discard duplicate set members", arguments: [
        ("Set<Int>([])", 0), ("Set<Int>([1])", 1), ("Set<Int>([1, 1])", 1)
    ])
    func preservesLiteralSetSemantics(_ domain: String, _ count: Int) throws {
        let source = SpecParser.parseSpecClosure(named: "LiteralDomain", try parseSpecTestClosure("""
        { scope in
            let value = Var<Int>("value")
            Variable(value, 0)
            Do(Step.select, over: \(domain)) { member in Assign(value, to: member) }
        }
        """), sourceTypes: .init(enums: [parserTestEnum("Step", cases: ["select": .string("select")])]))
        #expect(source.diagnostics.isEmpty)
        let compilation = try source.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let action = try #require(program.behavior.actions.first)
        let binding = try #require(action.bindings.first)
        #expect(program.bindingTypes[binding.binder] == .int)
        #expect(binding.literalMembers?.count == count)
    }

    @Test("independent action arguments preserve typed dispatch and ordered assignments")
    func dispatchesTypedArguments() throws {
        var machine = try ParameterizedAtomicSteps.Machine.makeMachine(configuration: .init(members: [0, 1]))
        #expect(try !machine.isEnabled(.transfer(source: 1, destination: 0)))
        #expect(try !machine.isEnabled(.select(member: 2)))
        try machine.send(.select(member: 1))
        #expect(machine.state.value == 1 && machine.state.copied == 1)
        try machine.send(.transfer(source: 1, destination: 0))
        #expect(machine.state.value == 0 && machine.state.copied == 0)
    }

    @Test("supplying an argument does not enable a configured empty domain")
    func explicitArgumentIsRejectedForEmptyDomain() throws {
        typealias Model = ParameterizedAtomicSteps
        var empty = try Model.Machine.makeMachine(configuration: .init(members: []))
        let before = empty.snapshot
        let action = Model.Action.select(member: 1)
        #expect(try empty.actionCandidates().isEmpty)
        #expect(try !empty.isEnabled(action))
        #expect(try empty.successors(for: action).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try empty.send(action) }
        #expect(empty.snapshot == before)

        let admitsOne = try Model.Machine.makeMachine(configuration: .init(members: [0, 1]))
        #expect(try admitsOne.successors(for: action).map(\.state.value) == [1])
    }

    @Test("configured domains retain all argument-labeled edges and default deadlock checks")
    func exploresConfiguredDomains() throws {
        let scenarios = try ParameterizedAtomicSteps.Machine.validationScenarios()
        #expect(scenarios.count == 3)
        for (index, scenario) in scenarios.enumerated() {
            let run = try NativeScenarioRun(scenario, maximumStates: 10)
            try run.validateExpectations()
            #expect(run.coverage.coversCompleteScenario)
            let exhaustive = try NativeModelRun(scenario.explore(maximumStates: 10), rendered: renderCorpusValidation(scenario))
            #expect(exhaustive.graph.graph.states.count == [1, 1, 2][index])
            #expect(exhaustive.graph.graph.edges.count == [0, 1, 6][index])
            #expect(exhaustive.checks.properties.values.allSatisfy { $0 == .satisfied })
            #expect(run.native.checks.properties.values.allSatisfy { $0 == (index == 0 ? .unavailable : .satisfied) })
            #expect(run.native.graph == (index == 0 ? nil : exhaustive.graph))
            let rendered = try renderCorpusValidation(scenario)
            #expect(rendered.actions.count == [0, 2, 6][index])
            #expect(!rendered.tlaBundle.tla.contains("VARIABLES pc"))
            #expect(rendered.tlaBundle.tla.contains("select(member)"))
            #expect(rendered.tlaBundle.tla.contains("transfer(source, destination)"))
            let compilation = try syntaxSpecification(ParameterizedAtomicSteps.self, in: "../../Sources/UpstreamParity/ValidationModels/ParameterizedAtomicSteps.swift")
            let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
            let builderSource = try program.renderModule().renderedModuleSource
            let generatedSource = rendered.tlaBundle.tla
            let differences = zip(builderSource.split(separator: "\n"), generatedSource.split(separator: "\n"))
                .filter { $0 != $1 }.map { "builder: \($0)\ngenerated: \($1)" }.joined(separator: "\n")
            #expect(builderSource == generatedSource, "\(differences)")
        }
    }

    @Test("three action arguments retain every Cartesian invocation and generated value")
    func exploresThreeArgumentCartesianActions() throws {
        let native = try ReachabilityGraph(initialMachines: ThreeArgumentActionModel.Machine.initialMachines(), maximumStates: 9)
        let zero = CanonicalState(bindings: ["value": .integer(0)])
        let combinations = [1, 2].flatMap { source in
            [10, 20].flatMap { destination in
                [100, 200].map { amount in (source, destination, amount) }
            }
        }
        let expected = try CanonicalGraph(
            initialStates: [zero],
            states: [zero] + combinations.map { source, destination, amount in
                CanonicalState(bindings: ["value": .integer(source + destination + amount)])
            },
            edges: combinations.map { source, destination, amount in
                let target = CanonicalState(bindings: ["value": .integer(source + destination + amount)])
                return CanonicalEdge(source: zero.key,
                    action: "transfer(\(source), \(destination), \(amount))", target: target.key)
            })
        #expect(try CanonicalGraph(native) == expected)

        var machine = try ThreeArgumentActionModel.Machine.makeMachine()
        #expect(try machine.isEnabled(.transfer(source: 2, destination: 20, amount: 200)))
        try machine.send(.transfer(source: 2, destination: 20, amount: 200))
        #expect(machine.state.value == 222)

        let rendered = try compiledFixture(ThreeArgumentActionModel.self, in: "ThreeArgumentActionFixtures.swift").render()
        #expect(rendered.tlaBundle.tla.contains("transfer(source, destination, amount) =="))
        #expect(rendered.actions.count == 8)
        #expect(rendered.actions.allSatisfy { $0.sourceName == "transfer" })
        #expect(Set(rendered.actions.map(\.arguments)) == Set(combinations.map { source, destination, amount in
            [.int(source), .int(destination), .int(amount)]
        }))
    }

    @Test("parameterized steps reject malformed domains, bindings, and scheduled placement", arguments: [
        "Do(Step.select, over: 1) { member in Skip() }",
        "Do(Step.select, over: Set<Int>([0])) { Skip() }",
        "Do(Step.select, over: Set<Int>([0])) { _ in Skip() }",
        "Do(Step.select, over: Set<Int>([0]), Set<Int>([1])) { member, member in Skip() }",
        "Do(Step.select, over: Set<Int>([0])) { first, second in Skip() }",
        "Do(Step.select, over: Set<Int>([0]), Set<Int>([1]), Set<Int>([2])) { first, second in Skip() }",
        "Do(Step.select, over: Set<Int>([0]), Set<Int>([1]), Set<Int>([2])) { first, second, first in Skip() }",
        "Do(Step.select, over: Set<Int>([0]), Set<Int>([1]), selected) { first, second, third in Skip() }",
        "Do(Step.select, over: selected) { member in Skip() }",
        "Do(Step.select, over: []) { member in Skip() }",
        "Do(Step.select, over: Set<Int>([0])) { member in Stop() }",
        "Algorithm(\"Scheduled\") { Do(Step.select, over: Set<Int>([0])) { member in Skip() } }"
    ])
    func rejectsInvalidBindings(_ body: String) throws {
        let source = SpecParser.parseSpecClosure(named: "Invalid", try parseSpecTestClosure("""
        { scope in
            let selected = Var<Set<Int>>("selected")
            Variable(selected, Set<Int>([0]))
            \(body)
        }
        """), sourceTypes: .init(enums: [parserTestEnum("Step", cases: ["select": .string("select")])]))
        #expect(throws: (any Error).self) {
            let compilation = try source.compile()
            _ = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
    }
}
