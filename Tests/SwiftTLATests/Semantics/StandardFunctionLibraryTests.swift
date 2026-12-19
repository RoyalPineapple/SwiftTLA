import SwiftTLA
import SwiftTLAMacros
import Testing

struct StandardFunctionLibraryTests {
    @Test("pointwise maps the first domain with the typed callback")
    func pointwiseUsesFirstDomainAndCallback() throws {
        var machine = try PointwiseFunctionModel.Machine.makeMachine()
        try machine.send(.combine)
        #expect(machine.state.result == [1: 8, 3: 26])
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

extension StandardFunctionLibraryTests {
    @Test("typed collection utilities preserve duplicate and empty behavior")
    func collectionUtilities() throws {
        var machine = try StandardUtilityModel.Machine.makeMachine()
        try machine.send(.inspect)
        #expect(machine.state.image == [1, 2])
        #expect(!machine.state.empty)
        try machine.send(.inspect)
        #expect(machine.state.overlaps)
        try machine.send(.last)
        #expect(machine.state.lastItem == 2)

        try machine.send(.clear)
        try machine.send(.inspect)
        #expect(machine.state.image.isEmpty)
        #expect(machine.state.empty)
        try machine.send(.inspect)
        #expect(!machine.state.overlaps)

        let model = try compiledFixture(StandardUtilityModel.self, in: "StandardFunctionLibraryFixtures.swift")
        let bundle = try model.render().tlaBundle
        let definition = try #require(bundle.imports.first { $0.name == "CollectionOperators" })
        #expect(definition.tla.contains("sequenceToSet(sequence)"))
        #expect(definition.tla.contains("DOMAIN sequence"))
        #expect(definition.tla.contains("last(sequence)"))
        #expect(bundle.tla.contains("CollectionOperators!sequenceToSet("))
    }
}

extension StandardFunctionLibraryTests {
    @Test("linked recursive lexicographic order decides first differences, equal values and prefixes")
    func recursiveZeroBasedOrder() throws {
        var machine = try LinkedLexicographicOrderModel.Machine.makeMachine()
        try machine.send(.compare)
        #expect(machine.state.ordered)
        try machine.send(.exchange)
        try machine.send(.compare)
        #expect(!machine.state.ordered)
        try machine.send(.properPrefix)
        try machine.send(.compare)
        #expect(machine.state.ordered)
        try machine.send(.empty)
        try machine.send(.compare)
        #expect(machine.state.ordered)
        try machine.send(.equal)
        try machine.send(.compare)
        #expect(machine.state.ordered)

        let model = try compiledFixture(LinkedLexicographicOrderModel.self, in: "StandardFunctionLibraryFixtures.swift")
        let bundle = try model.render().tlaBundle
        let definition = try #require(bundle.imports.first { $0.name == "ZeroBasedSequenceOperators" })
        let lines = definition.tla.split(separator: "\n")
        let declaration = try #require(lines.firstIndex { $0 == "RECURSIVE isLexLeq(_, _, _)" }, "\(definition.tla)")
        let recursiveDefinition = try #require(lines.firstIndex { $0.hasPrefix("isLexLeq(left, right, index) == ") },
            "\(definition.tla)")
        #expect(declaration < recursiveDefinition)
        let recursiveBody = lines[recursiveDefinition]
        #expect(recursiveBody.contains("left[index]"))
        #expect(recursiveBody.contains("right[index]"))
        #expect(recursiveBody.contains("isLexLeq(left, right, (index + 1))"))
        #expect(lines.contains("lexicographicallyPrecedesOrEquals(left, right) == isLexLeq(left, right, 0)"))
        #expect(bundle.tla.contains("ZeroBasedSequenceOperators!lexicographicallyPrecedesOrEquals("))
    }
}

// The last element of an empty array is a read outside it: the author's method stops the program, as it does in the app.
// Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the child.
#if os(macOS) || os(Linux)
extension StandardFunctionLibraryTests {
    @Test("the last element of an empty array stops the process")
    func missingLastStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? StandardUtilityModel.Machine.makeMachine()
            _ = try? machine?.send(.clear)
            _ = try? machine?.send(.last)
        }
    }
}
#endif
