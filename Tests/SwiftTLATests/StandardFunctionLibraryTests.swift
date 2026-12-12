import SwiftTLA
import SwiftTLAMacros
import Testing

struct StandardFunctionLibraryTests {
    @Test("pointwise maps the first domain with the typed callback and preserves missing-key failure")
    func pointwiseUsesFirstDomainAndCallback() throws {
        var machine = try PointwiseFunctionModel.Machine.makeMachine()
        try machine.send(.combine)
        #expect(machine.state.result == [1: 8, 3: 26])
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.functionArgumentOutsideDomain) { try machine.send(.missing) }
        #expect(machine.snapshot == before)
    }

    @Test("range retains only values and restrict returns exactly the requested keys")
    func restrictAndRange() throws {
        var machine = try PointwiseFunctionModel.Machine.makeMachine()
        try machine.send(.range)
        #expect(machine.state.image.isEmpty)
        try machine.send(.combine)
        try machine.send(.range)
        #expect(machine.state.image == [8, 26])
        try machine.send(.restrict)
        #expect(machine.state.result == [3: 30])
        try machine.send(.range)
        #expect(machine.state.image == [30])

        #expect(FunctionOperators.range([1: 9, 2: 9, 3: 4]) == [9, 4])
    }

    @Test("the linked pointwise definition has the first function domain and a two-argument operator")
    func exportsPointwiseDomainAndOperator() throws {
        let model = try compiledFixture(PointwiseFunctionModel.self, in: "StandardFunctionLibraryFixtures.swift")
        let bundle = try model.render().tlaBundle
        let definition = try #require(bundle.imports.first { $0.name == "FunctionOperators" }?.tla)
        #expect(definition.contains("pointwise(left, right, combine(_, _))"))
        #expect(definition.contains("DOMAIN left"))
        #expect(definition.contains("combine(left["))
        #expect(definition.contains("right["))
        #expect(definition.contains("restrict(function, domain)"))
        #expect(definition.contains("range(function)"))
        #expect(bundle.tla.contains("FunctionOperators"))
    }
}
