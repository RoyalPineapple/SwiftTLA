import SwiftTLA
import SwiftTLAMacros
import Testing

struct StandardFoldLibraryTests {
    @Test("The linked fold chooses from the remaining set and evaluates each mapping before descending")
    func checkedFoldOrder() throws {
        var machine = try StandardFoldLibraryModel.Machine.makeMachine()
        try machine.send(.fold)
        #expect(machine.state.total == -35)
        try machine.send(.empty)
        #expect(machine.state.total == 5)
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 3])) {
            try machine.send(.overflow)
        }
        #expect(machine.snapshot == before)
    }

    @Test("Direct Swift uses the same choose, map and combine order")
    func authoredFoldOrder() {
        var trace: [String] = []
        let result = FoldOperators.mapThenFoldSet(
            { mapped, rest in
                trace.append("combine \(mapped)")
                return mapped - 2 * rest
            }, base: 5,
            mapping: { item in
                trace.append("map \(item)")
                return item * item
            },
            choose: { remaining in
                let selected = remaining.max()!
                trace.append("choose \(selected)")
                return selected
            }, over: Set([1, 2, 3]))
        #expect(result == -35)
        #expect(trace == ["choose 3", "map 3", "choose 2", "map 2", "choose 1", "map 1", "combine 1", "combine 4", "combine 9"])
    }

    @Test("The linked fold exports scoped recursion with captured operator operands")
    func exportsScopedFold() throws {
        let model = try compiledFixture(StandardFoldLibraryModel.self, in: "StandardFoldLibraryFixtures.swift")
        let bundle = try model.render().tlaBundle
        let definition = try #require(bundle.imports.first { $0.name == "FoldOperators" })
        #expect(definition.tla.contains("mapThenFoldSet(combine(_, _), base, mapping(_), choose(_), elements)"))
        #expect(definition.tla.contains("LET RECURSIVE iter(_)"))
        #expect(definition.tla.contains("combine(mapping(selected), iter("))
        #expect(bundle.tla.contains("FoldOperators!mapThenFoldSet("))
    }
}

extension StandardFoldLibraryTests {
    @Test("Local recursion shadows the member helper and uses its own value argument")
    func preservesLocalFoldShadowing() throws {
        var machine = try LocalFoldShadowModel.Machine.makeMachine()
        try machine.send(.fold)
        #expect(machine.state.total == 6)

        let model = try compiledFixture(LocalFoldShadowModel.self, in: "StandardFoldLibraryFixtures.swift")
        #expect(try model.render().tlaBundle.root.tla.contains("LET RECURSIVE iter(_)"))
    }
}
