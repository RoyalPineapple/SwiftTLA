import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct SymbolicConfigurationTests {
    @Test func stringDomainChecksMembershipWithoutEnumeratingStrings() throws {
        #expect(try evaluateClosed(.in(.value(.string("new")), FormalString.all.stateExpr)) == .bool(true))
        #expect(throws: EvalError.nonEnumerableStringDomain) { try evaluateClosed(FormalString.all.stateExpr) }
        #expect(throws: NativeMachineEvaluationError.nonEnumerableStringDomain) {
            _ = try _NativeMachineOperations.stringSet() as Set<String>
        }
    }

    @Test func nestedOffersCheckTheirActualFiniteIngredientDomain() throws {
        let ingredients = (1...6).map { TLAValue.constant("ingredient\($0)") }
        let shape = FormalValueShape.finite(typeName: "Ingredient", values: ingredients)
        func offers(_ values: [TLAValue]) -> StateExpr {
            let domain = StateExpr.assertView(.setLiteral(values.map(StateExpr.value)), .set(shape))
            return .powerSet(.powerSet(domain))
        }
        let candidate = StateExpr.value(.set([.set([ingredients[0], ingredients[5]])]))
        #expect(try evaluateClosed(.in(candidate, offers(ingredients))) == .bool(true))
        #expect(try evaluateClosed(.in(candidate, offers(Array(ingredients.prefix(2))))) == .bool(false))
        let unknown = StateExpr.value(.set([.set([.constant("unknown")])]))
        #expect(try evaluateClosed(.in(unknown, offers(ingredients))) == .bool(false))
    }

    @Test("Configuration validates symbolic membership without enumerating legal domains")
    func validatesMembership() throws {
        let input = Array(repeating: 2, count: 10_000)
        let configuration = try SymbolicConfigurationModel.Configuration(
            members: [1, 2], input: input, limit: 1_000_000_000)
        var machine = try SymbolicConfigurationModel.Machine.makeMachine(configuration: configuration)
        #expect(machine.state.sequence == input)
        try machine.send(.append)
        #expect(machine.state.sequence == input + [1])

        let empty = try SymbolicConfigurationModel.Configuration(members: [], input: [], limit: 0)
        #expect(try SymbolicConfigurationModel.Machine.makeMachine(configuration: empty).state.sequence.isEmpty)
        for (members, input, limit): (Set<Int>, [Int], Int) in [
            ([1, 2], [3], 0), ([], [1], 0), ([3], [], 0),
            ([1, 2], [], -1), ([1, 2], [], 1_000_000_001)
        ] {
            #expect(throws: GeneratedMachineStateDiagnostic.self) {
                try SymbolicConfigurationModel.Configuration(members: members, input: input, limit: limit)
            }
        }
        let scenarios = try SymbolicConfigurationModel.Machine.validationScenarios()
        #expect(scenarios.count == 1)
        #expect(scenarios[0].configuration.input == [1, 2])
        let first = try compiledFixture(SymbolicConfigurationModel.self, in: "SymbolicConfigurationFixtures.swift").render(configuration: configuration).tlaBundle
        let second = try compiledFixture(SymbolicConfigurationModel.self, in: "SymbolicConfigurationFixtures.swift").render(configuration: empty).tlaBundle
        let emptyBinding = "__SwiftTLAParameter1 == <<>>"
        let inputBinding = "__SwiftTLAParameter1 == \(input.tlaValue)"
        #expect(second.tla.contains(emptyBinding))
        #expect(first.tla == second.tla.replacingOccurrences(of: emptyBinding, with: inputBinding))
        #expect(first.cfg != second.cfg)
        #expect(first.tla.contains("input \\in Seq(members)"))
        #expect(first.tla.split(separator: "\n").contains {
            $0.hasPrefix("append ==") && $0.contains("(1 \\in members)")
        })
    }
}
