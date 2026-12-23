import SwiftTLACompilerSupport
import Testing
import UpstreamParity
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct SetConfigurationTests {
    @Test("Swift set parameters preserve generated types across scenario populations")
    func variesPopulation() throws {
        let scenarios = try SetConfiguredMachine.scenarios()
        #expect(scenarios.count == 2)
        #expect(scenarios.map { $0.configuration.nodes.count } == [1, 3])
        let first = try checkedScenario(scenarios[0], in: "SetConfigurationFixtures.swift")
        let second = try checkedScenario(scenarios[1], in: "SetConfigurationFixtures.swift")
        #expect(first.tlaBundle.tla == second.tlaBundle.tla)
        #expect(first.tlaBundle.cfg.contains("CONSTANT nodes = {1}"))
        #expect(second.tlaBundle.cfg.contains("CONSTANT nodes = {1, 2, 3}"))
        #expect(first.checkNames == ["Members", "Quorum"])
        for scenario in scenarios {
            var machine = try #require(scenario.initialMachines().first)
            let transitionBefore = machine.state
            let snapshot = machine.snapshot
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "adopt is a step inside the model, not an input")) { try machine.send(.adopt) }
            #expect(machine.snapshot == snapshot)
            try machine.step(.adopt)
            let selected: Set<Int> = machine.state.selected
            #expect(selected == scenario.configuration.nodes)
            #expect(transitionBefore.selected.isEmpty)
            let graph = try scenario.explore(maximumStates: 10)
            #expect(graph.transitions.count == 2)
            #expect(graph.deadlockedStates.count == 1)
            guard case .reached = graph.reachabilityResults[.Quorum] else {
                Issue.record("Missing quorum witness")
                continue
            }
        }
    }

    @Test("set membership in @In rejects invalid configurations")
    func validatesDomains() throws {
        #expect(throws: GeneratedMachineStateDiagnostic.self) {
            try SetConfiguredMachine.Configuration(nodes: [2], quorum: 1)
        }
        #expect(throws: GeneratedMachineStateDiagnostic.self) {
            try SetConfiguredMachine.Configuration(nodes: [], quorum: 0)
        }
        let configuration = try SetConfiguredMachine.Configuration(nodes: [1, 2, 3], quorum: 3)
        #expect(configuration.nodes == [1, 2, 3])
    }

    @Test("Swift set projection rejects invalid and lossy values")
    func validatesProjection() throws {
        let value: Set<Set<Int>> = [[1], [2, 3]]
        #expect(Set<Set<Int>>(formalValue: value.tlaValue) == value)
        #expect(Set<Int>(formalValue: .set([.int(1), .string("1")])) == nil)
        #expect(Set<Int>(formalValue: .tuple([.int(1)])) == nil)
        let collision: Set<CollidingSetMember> = [.init(id: 1), .init(id: 2)]
        #expect(collision.sourceIssue != nil)
        #expect(Set<CollidingSetMember>(formalValue: .set([.int(1)])) == nil)
    }

    @Test("set types and parameter identities survive lowering")
    func retainsResolvedTypes() throws {
        let model = try compiledFixture(SetConfiguredMachine.self, in: "SetConfigurationFixtures.swift")
        let spec = model.parsedSpecification
        let program = model.program
        let parameter = try #require(program.layout.parameters.first)
        #expect(parameter.reference == spec.parameters[0].reference)
        #expect(program.bindingTypes[parameter.binder] == .set(.int))
        #expect(program.behavior.parameterDomains[parameter.binder]?.resultType == .set(.set(.int)))
        let declaration = try fixtureDeclaration(of: "SetConfiguredMachine", in: "SetConfigurationFixtures.swift")
        let checked = try checkedModel(source: declaration.description, declaration: "SetConfiguredMachine")
        let predicate = try #require(checked.claims.first { $0.name.tla == "Members" })
        #expect(predicate.role == .invariant)
        #expect(predicate.condition.type == .bool)
        guard case .apply(.setIsSubset, let operands) = predicate.condition.kind, operands.count == 2,
              case .field(let selected) = operands[0].kind, case .setting(let nodes) = operands[1].kind else {
            Issue.record("Expected Members to compare the selected set with the configured nodes")
            return
        }
        #expect(checked.fields[selected.index].name.swift == "selected")
        #expect(checked.settings[nodes.index].name.swift == parameter.reference.name)
        #expect(operands.map(\.type) == [.set(.int), .set(.int)])
        #expect(checked.settings[nodes.index].type == .set(.int))
        #expect(checked.settings[nodes.index].domain?.type == .set(.set(.int)))
    }

    @Test("qualified Swift set constructors retain their declared type")
    func parsesQualifiedConstructor() throws {
        let source = Parser.parse(source: "Swift.Set<Int>([1, 2])")
        let expression = try #require(source.statements.first?.item.as(ExprSyntax.self))
        #expect(ModelParser.decodeTypedFacadeValue(expression) == .setLiteral([.int(1), .int(2)]))
    }
}
