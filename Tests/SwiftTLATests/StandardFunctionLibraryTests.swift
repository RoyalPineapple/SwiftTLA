import SwiftTLA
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

    @Test("the linked pointwise definition has the first function domain and a two-argument operator")
    func exportsPointwiseDomainAndOperator() throws {
        let model = try compiledFixture(PointwiseFunctionModel.self, in: "StandardFunctionLibraryFixtures.swift")
        let bundle = try model.render().tlaBundle
        let definition = try #require(bundle.imports.first { $0.name == "FunctionOperators" }?.tla)
        #expect(definition.contains("pointwise(left, right, combine(_, _))"))
        #expect(definition.contains("DOMAIN left"))
        #expect(definition.contains("combine(left["))
        #expect(definition.contains("right["))
        #expect(bundle.tla.contains("FunctionOperators"))
    }
}
