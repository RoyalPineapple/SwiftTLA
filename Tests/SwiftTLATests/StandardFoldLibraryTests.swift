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
            { (mapped: Int, rest: Int) -> Int in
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

    @Test("The fold exports scoped recursion with captured operator operands")
    func exportsScopedFold() throws {
        let model = try compiledFixture(StandardFoldLibraryModel.self, in: "StandardFoldLibraryFixtures.swift")
        let rendered = try model.render()
        let tla = rendered.tlaBundle.root.tla
        let lines = tla.split(whereSeparator: \.isNewline)
        let header = #/^(mapThenFoldSet(?:_[0-9]+)?)\(combine\(_, _\), (\w+), mapping\(_\), choose\(_\), (\w+)\) == \(LET RECURSIVE (\w+)\(_\)$/#
        var definitions: Set<Substring> = []
        for (index, line) in lines.enumerated() {
            guard let definition = line.wholeMatch(of: header) else { continue }
            definitions.insert(definition.1)
            let local = try #require(lines.dropFirst(index + 1).first, "\(tla)")
            let signature = try #require(local.firstMatch(of: #/^\s*(\w+)\((\w+)\) == \(IF /#), "\(tla)")
            let selection = try #require(local.firstMatch(of: #/\bLET (\w+) == choose\((\w+)\) IN /#), "\(tla)")
            let iterator = definition.4
            let remainder = signature.2
            let selected = selection.1
            #expect(signature.1 == iterator, "\(tla)")
            #expect(selection.2 == remainder, "\(tla)")
            #expect(local.contains("(IF (~(Cardinality(\(remainder)) = 0)) THEN "), "\(tla)")
            #expect(local.contains("combine(mapping(\(selected)), \(iterator)((\(remainder) \\ {\(selected)})))"), "\(tla)")
            #expect(local.contains("ELSE \(definition.2)) IN \(iterator)(\(definition.3))"), "\(tla)")
        }

        var calledDefinitions: Set<Substring> = []
        for action in ["fold", "empty", "overflow"] {
            let emitted = try #require(rendered.actions.first { $0.sourceName == action }, "\(tla)")
            let line = try #require(lines.first { $0.hasPrefix("\(emitted.renderedName) == ") }, "\(tla)")
            let arguments = #/\btotal' = (\w+)\(LAMBDA (\w+), (\w+) : ([^,]+), 5, LAMBDA (\w+) : ([^,]+), LAMBDA (\w+) : /#
            let call = try #require(line.firstMatch(of: arguments), "\(line)\n\(tla)")
            #expect(definitions.contains(call.1), "\(tla)")
            calledDefinitions.insert(call.1)
            #expect(call.4 == "(\(call.2) - (2 * \(call.3)))", "\(line)")
            let mapped = action == "overflow" ? "(\(Int.max) + \(call.5))" : "(\(call.5) * \(call.5))"
            #expect(call.6 == mapped, "\(line)")

            let tail = line[call.range.upperBound...]
            let choice = try #require(tail.firstMatch(of: #/^(.+), (elements|\{\})\)/#), "\(line)")
            let members = try #require(choice.1.firstMatch(of: #/\{(\w+) \\in (\w+) : /#), "\(line)")
            #expect(members.2 == call.7, "\(line)")
            #expect(choice.1.contains("CHOOSE \(members.1) \\in "), "\(line)")
            if action == "empty" {
                #expect(choice.2 == "{}", "\(line)")
                #expect(choice.1[members.range.upperBound...].hasPrefix("TRUE}"), "\(line)")
            } else {
                #expect(choice.2 == "elements", "\(line)")
                let maximum = try #require(choice.1.firstMatch(of: #/\\A (\w+) \\in (\w+): /#), "\(line)")
                #expect(maximum.2 == call.7, "\(line)")
                #expect(choice.1[maximum.range.upperBound...].hasPrefix("(\(members.1) >= \(maximum.1))"), "\(line)")
            }
        }
        #expect(calledDefinitions == definitions, "\(tla)")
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
