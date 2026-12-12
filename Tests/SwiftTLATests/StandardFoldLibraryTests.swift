import Foundation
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

        try #require(definitions.count == 1, "\(tla)")

        var checkedHelpers: Set<Substring> = []
        for action in ["fold", "empty", "overflow"] {
            let emitted = try #require(rendered.actions.first { $0.sourceName == action }, "\(tla)")
            let line = try #require(lines.first { $0.hasPrefix("\(emitted.renderedName) == ") }, "\(tla)")
            let call = try #require(line.firstMatch(of: #/ == \(LET (\w+) == (__SwiftTLACheckedCall[0-9]+)\(/#), "\(line)")
            let assignment = try #require(line.firstMatch(of: #/ THEN \(LET (\w+) == \w+\.value IN /#), "\(line)")
            let (result, helper, value) = (call.1, call.2, assignment.1)
            #expect(checkedHelpers.insert(helper).inserted, "\(line)")
            let members = action == "empty" ? "{}" : "elements"
            let input = "\(helper)(\(cell("5")), \(cell(members)))"
            let body = "(LET \(value) == \(result).value IN ((TRUE /\\ total' = \(value)) /\\ UNCHANGED elements))"
            #expect(line == "\(emitted.renderedName) == (LET \(result) == \(input) IN IF \(result).site = 0 THEN \(body) ELSE FALSE)")
            try checkFoldHelper(helper, in: lines, action: action)
        }
    }

    private func cell(_ value: String) -> String { "[site |-> 0, operands |-> <<>>, value |-> \(value)]" }

    private func checkFoldHelper(_ helper: Substring, in lines: [Substring], action: String) throws {
        let signature = #/^LOCAL (\w+)\((\w+), (\w+)\) == \(LET RECURSIVE (\w+)\(_, _\), (\w+)\(_, _\), (\w+)\(_, _\), (\w+)\(_\), (\w+)\(_\)$/#
        let index = try #require(lines.firstIndex { $0.hasPrefix("LOCAL \(helper)(") })
        let header = try #require(lines[index].wholeMatch(of: signature), "\(lines[index])")
        let (entry, iterate, combine, map, choose) = (header.4, header.5, header.6, header.7, header.8)
        #expect(Set([entry, iterate, combine, map, choose]).count == 5)
        let code = lines.dropFirst(index + 1).prefix(6).map { $0.trimmingCharacters(in: .whitespaces) }
        try #require(code.count == 6)
        func binding(_ ordinal: Int) -> String { "\(helper)Cell\(ordinal)" }
        #expect(code[0] == "\(entry)(\(binding(0)), \(binding(1))) == \(iterate)(\(binding(1)), \(binding(0)))")
        #expect(code[5] == "IN \(entry)(\(header.2), \(header.3)))")

        let (remaining, base, selected) = (binding(2), binding(3), binding(8))
        let recursion = "(LET \(selected) == \(choose)(\(remaining)) IN \(combine)(\(map)(\(selected)), \(iterate)("
        let singleton = "(LET \(binding(9)) == \(selected) IN IF \(binding(9)).site = 0 THEN \(cell("{\(binding(9)).value}")) ELSE \(binding(9)))"
        let difference = "(LET \(binding(10)) == \(remaining) IN IF \(binding(10)).site = 0 THEN "
            + "(LET \(binding(11)) == \(singleton) IN IF \(binding(11)).site = 0 THEN "
            + "\(cell("(\(binding(10)).value \\ \(binding(11)).value)")) ELSE \(binding(11))) ELSE \(binding(10)))"
        let count = "(LET \(binding(4)) == \(remaining) IN IF \(binding(4)).site = 0 THEN "
            + "\(cell("Cardinality(\(binding(4)).value)")) ELSE \(binding(4)))"
        let empty = "(LET \(binding(5)) == \(count) IN IF \(binding(5)).site = 0 THEN "
            + "(LET \(binding(6)) == \(cell("0")) IN IF \(binding(6)).site = 0 THEN "
            + "\(cell("(\(binding(5)).value = \(binding(6)).value)")) ELSE \(binding(6))) ELSE \(binding(5)))"
        let nonempty = "(LET \(binding(7)) == \(empty) IN IF \(binding(7)).site = 0 THEN "
            + "\(cell("(~\(binding(7)).value)")) ELSE \(binding(7)))"
        #expect(code[1] == "\(iterate)(\(remaining), \(base)) == (LET \(binding(12)) == \(nonempty) IN IF \(binding(12)).site = 0 THEN "
            + "(IF \(binding(12)).value THEN \(recursion)\(difference), \(base)))) ELSE \(base)) ELSE \(binding(12)))")

        let (factor, rest, mapped, product) = (binding(15), binding(16), binding(17), binding(18))
        #expect(code[2].hasPrefix("\(combine)(\(binding(13)), \(binding(14))) == (LET \(mapped) == \(binding(13)) IN IF \(mapped).site = 0 THEN "
            + "(LET \(product) == (LET \(factor) == \(cell("2")) IN IF \(factor).site = 0 THEN "
            + "(LET \(rest) == \(binding(14)) IN IF \(rest).site = 0 THEN "))
        #expect(code[2].contains("THEN \(cell("(\(factor).value * \(rest).value)")) ELSE [site |-> 1, operands |-> <<\(factor).value, \(rest).value>>]) "
            + "ELSE \(rest)) ELSE \(factor)) IN IF \(product).site = 0 THEN "))
        #expect(code[2].hasSuffix("THEN \(cell("(\(mapped).value - \(product).value)")) ELSE [site |-> 2, operands |-> <<\(mapped).value, \(product).value>>]) "
            + "ELSE \(product)) ELSE \(mapped))"))

        let (item, left, right) = (binding(19), binding(20), binding(21))
        // The export spells Int.max using decimal limbs that fit in individual TLC integer tokens.
        let maximum = "((9 * 1000000000 + 223372036) * 1000000000 + 854775807)"
        let lhs = action == "overflow" ? cell(maximum) : item
        let arithmetic = "(\(left).value \(action == "overflow" ? "+" : "*") \(right).value)"
        #expect(code[3].hasPrefix("\(map)(\(item)) == (LET \(left) == \(lhs) IN IF \(left).site = 0 THEN "
            + "(LET \(right) == \(item) IN IF \(right).site = 0 THEN "))
        #expect(code[3].hasSuffix("THEN \(cell(arithmetic)) ELSE [site |-> 3, operands |-> <<\(left).value, \(right).value>>]) ELSE \(right)) ELSE \(left))"))

        let selector = try #require(code[4].firstMatch(of: #/ == \{(\w+) \\in /#), "\(code[4])").1
        let (input, selection, candidates, other) = (binding(22), binding(23), binding(24), binding(25))
        let order = action == "empty" ? "TRUE" : "(\\A other \\in \(selection).value : (\(selector) >= other))"
        let chosen = "(CHOOSE \(selector) \\in \(candidates) : \\A \(other) \\in \(candidates) : \(selector) <= \(other))"
        #expect(code[4] == "\(choose)(\(input)) == (LET \(selection) == \(input) IN IF \(selection).site = 0 THEN "
            + "(LET \(candidates) == {\(selector) \\in \(selection).value : \(order)} IN IF \(candidates) = {} THEN "
            + "[site |-> 4, operands |-> <<>>] ELSE \(cell(chosen))) ELSE \(selection))")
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
