import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ParameterizedAtomicStepTests {
    @Test("literal action domains retain empty-set types and discard duplicate set members", arguments: [
        ("Set<Int>([])", 0), ("Set<Int>([1])", 1), ("Set<Int>([1, 1])", 1)
    ])
    func preservesLiteralSetSemantics(_ domain: String, _ count: Int) throws {
        let source = ModelParser.parseSpecClosure(named: "LiteralDomain", try parseSpecTestClosure("""
        { scope in
            let value = Var<Int>("value")
            Variable(value, 0)
            Do(Step.select, over: \(domain)) { member in Assign(value, to: member) }
        }
        """), sourceTypes: .init(enums: [parserTestEnum("Step", cases: ["select": .string("select")])]))
        #expect(source.diagnostics.isEmpty)
        let compilation = try source.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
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
        let scenarios = try ParameterizedAtomicSteps.scenarios()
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
            let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
            let builderSource = try program.renderModule().renderedModuleSource
            let generatedSource = rendered.tlaBundle.tla
            let differences = zip(builderSource.split(separator: "\n"), generatedSource.split(separator: "\n"))
                .filter { $0 != $1 }.map { "builder: \($0)\ngenerated: \($1)" }.joined(separator: "\n")
            #expect(builderSource == generatedSource, "\(differences)")
        }
    }

    @Test("unequal action domains preserve positional bindings and an empty domain contributes no actions")
    func exploresThreeArgumentCartesianActions() throws {
        typealias Model = ThreeArgumentActionModel
        let steps = try syntaxSource(Model.self, in: "ThreeArgumentActionFixtures.swift").sourceAtomicSteps
        let transfer = try #require(steps.first { $0.model.label.name == "transfer" })
        #expect(transfer.bindings.map(\.name) == ["source", "destination", "amount"])
        #expect(try transfer.bindings.map { try evaluateClosed($0.domain) } == [
            .set([.int(2)]), .set([.int(10), .int(20)]), .set([.int(100), .int(200), .int(300)])
        ])
        let write = AlgorithmStatementModel.set(target: .root("value"),
            value: .add(.subtract(.variable("amount"), .variable("destination")), .variable("source")))
        #expect(transfer.model.statements.last == write)
        let blocked = try #require(steps.first { $0.model.label.name == "blocked" })
        #expect(blocked.bindings.map(\.name) == ["source", "admitted"])
        #expect(blocked.bindings.map(\.generatedSwiftType) == ["Int", "Bool"])
        #expect(try blocked.bindings.map { try evaluateClosed($0.domain) } == [.set([.int(2)]), .set([])])

        let native = try ReachabilityGraph(initialMachines: Model.Machine.initialMachines(), maximumStates: 7)
        let zero = CanonicalState(bindings: ["value": .integer(0)])
        let combinations = [10, 20].flatMap { destination in
            [100, 200, 300].map { amount in (2, destination, amount) }
        }
        let expected = try CanonicalGraph(
            initialStates: [zero],
            states: [zero] + combinations.map { source, destination, amount in
                CanonicalState(bindings: ["value": .integer(amount - destination + source)])
            },
            edges: combinations.map { source, destination, amount in
                let target = CanonicalState(bindings: ["value": .integer(amount - destination + source)])
                return CanonicalEdge(source: zero.key,
                    action: "transfer(\(source), \(destination), \(amount))", target: target.key)
            })
        #expect(try CanonicalGraph(native) == expected)

        var machine = try Model.Machine.makeMachine()
        let candidates = combinations.map { source, destination, amount in
            Model.Action.transfer(source: source, destination: destination, amount: amount)
        }
        #expect(try machine.actionCandidates() == candidates)
        let before = machine.snapshot
        let unavailable = Model.Action.blocked(source: 2, admitted: true)
        #expect(try !machine.isEnabled(unavailable))
        #expect(try machine.successors(for: unavailable).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(unavailable) }
        #expect(machine.snapshot == before)
        #expect(try machine.isEnabled(.transfer(source: 2, destination: 20, amount: 200)))
        try machine.send(.transfer(source: 2, destination: 20, amount: 200))
        #expect(machine.state.value == 182)

        let rendered = try compiledFixture(ThreeArgumentActionModel.self, in: "ThreeArgumentActionFixtures.swift").render()
        #expect(rendered.tlaBundle.tla.contains("transfer(source, destination, amount) =="))
        #expect(rendered.actions.count == 6)
        #expect(rendered.actions.allSatisfy { $0.sourceName == "transfer" })
        #expect(Set(rendered.actions.map(\.arguments)) == Set(combinations.map { source, destination, amount in
            [.int(source), .int(destination), .int(amount)]
        }))
    }

    @Test("direct Do construction preserves the nullary form and the unary default binder")
    func constructsNullaryAndUnaryActions() {
        enum Label: String, CaseIterable, Sendable { case select }
        let unbound = Do(Label.select) { Skip() }
        #expect(unbound.bindings.isEmpty)
        #expect(unbound.model.statements == [.skip])

        let bound = Do(Label.select, over: Set<Int>([7])) { value in Assert(value > 0) }
        #expect(bound.bindings == [.init(name: "member", domain: .value(.set([.int(7)])), generatedSwiftType: "Int")])
        #expect(bound.model.statements == [.assert(.greaterThan(.variable("member"), .value(.int(0))))])
    }

    @Test("invalid Do domains and binder counts report the authored grammar", arguments: [
        ("Do(Step.select, over: Set<Int>([0]), Set<Int>([1]), Set<Int>([2]), Set<Int>([3])) { first, second, third, fourth in Skip() }",
         "Parameterized Do requires a typed label and one through three domains after over:."),
        ("Do(Step.select, over: Set<Int>([0])) { Skip() }",
         "Name each Do argument once in its closure, with one name per domain."),
        ("Do(Step.select, over: []) { member in Skip() }",
         "Do requires a typed finite set with a resolved element type for each domain.")
    ])
    func explainsInvalidDomains(_ body: String, _ diagnostic: String) throws {
        let source = ModelParser.parseSpecClosure(named: "InvalidDomains", try parseSpecTestClosure("""
        { scope in
            \(body)
        }
        """), sourceTypes: .init(enums: [parserTestEnum("Step", cases: ["select": .string("select")])]))
        #expect(source.diagnostics.map(\.message) == [diagnostic])
    }

    @Test("parameterized steps reject malformed domains, bindings, and scheduled placement", arguments: [
        "Do(Step.select, over: 1) { member in Skip() }",
        "Do(Step.select, over: Set<Int>([0])) { _ in Skip() }",
        "Do(Step.select, over: Set<Int>([0]), Set<Int>([1])) { member, member in Skip() }",
        "Do(Step.select, over: Set<Int>([0])) { first, second in Skip() }",
        "Do(Step.select, over: Set<Int>([0]), Set<Int>([1]), Set<Int>([2])) { first, second in Skip() }",
        "Do(Step.select, over: Set<Int>([0]), Set<Int>([1]), Set<Int>([2])) { first, second, first in Skip() }",
        "Do(Step.select, over: Set<Int>([0]), Set<Int>([1]), selected) { first, second, third in Skip() }",
        "Do(Step.select, over: selected) { member in Skip() }",
        "Do(Step.select, over: Set<Int>([0])) { member in Stop() }",
        "Algorithm(\"Scheduled\") { Do(Step.select, over: Set<Int>([0])) { member in Skip() } }"
    ])
    func rejectsInvalidBindings(_ body: String) throws {
        let source = ModelParser.parseSpecClosure(named: "Invalid", try parseSpecTestClosure("""
        { scope in
            let selected = Var<Set<Int>>("selected")
            Variable(selected, Set<Int>([0]))
            \(body)
        }
        """), sourceTypes: .init(enums: [parserTestEnum("Step", cases: ["select": .string("select")])]))
        #expect(throws: (any Error).self) {
            let compilation = try source.compile()
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
    }
}
