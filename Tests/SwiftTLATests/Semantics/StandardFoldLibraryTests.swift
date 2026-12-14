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
        func bind(_ name: String, to input: String, then next: String) -> String {
            "(LET \(name) == \(input) IN IF \(name).site = 0 THEN \(next) ELSE \(name))"
        }
        let start = bind(binding(2), to: binding(1), then: "\(iterate)(\(binding(2)), \(binding(0)))")
        #expect(code[0] == "\(entry)(\(binding(0)), \(binding(1))) == \(start)")
        #expect(code[5] == "IN \(entry)(\(header.2), \(header.3)))")

        let (remaining, base, selected) = (binding(3), binding(4), binding(9))
        let count = bind(binding(5), to: remaining, then: cell("Cardinality(\(binding(5)).value)"))
        let empty = bind(binding(6), to: count, then:
            bind(binding(7), to: cell("0"), then: cell("(\(binding(6)).value = \(binding(7)).value)")))
        let nonempty = bind(binding(8), to: empty, then: cell("(~\(binding(8)).value)"))
        let singleton = bind(binding(10), to: selected, then: cell("{\(binding(10)).value}"))
        let difference = bind(binding(11), to: remaining, then:
            bind(binding(12), to: singleton, then: cell("(\(binding(11)).value \\ \(binding(12)).value)")))
        let recurse = bind(binding(13), to: difference, then: "\(iterate)(\(binding(13)), \(base))")
        let foldSelected = bind(selected, to: "\(choose)(\(remaining))", then: "\(combine)(\(map)(\(selected)), \(recurse))")
        let iterateBody = bind(binding(14), to: nonempty, then: "(IF \(binding(14)).value THEN \(foldSelected) ELSE \(base))")
        #expect(code[1] == "\(iterate)(\(remaining), \(base)) == \(iterateBody)")

        // The export spells the signed bounds using decimal limbs that fit in individual TLC integer tokens.
        let minimum = "((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)"
        let maximum = "((9 * 1000000000 + 223372036) * 1000000000 + 854775807)"
        func checked(_ op: String, _ left: String, _ right: String, site: Int) -> String {
            let lhs = left + ".value", rhs = right + ".value"
            let limit = op == "*" ? "40000" : "1000000000"
            let small = "(\(lhs) >= -\(limit) /\\ \(lhs) <= \(limit) /\\ \(rhs) >= -\(limit) /\\ \(rhs) <= \(limit))"
            let guarded: String
            switch op {
            case "*":
                guarded = "(\(lhs) * \(rhs) >= \(minimum) /\\ \(lhs) * \(rhs) <= \(maximum))"
            case "-":
                guarded = "(IF \(rhs) > 0 THEN \(lhs) >= \(minimum) + (\(rhs)) "
                    + "ELSE IF \(rhs) < 0 THEN \(lhs) <= \(maximum) + (\(rhs)) ELSE TRUE)"
            default:
                guarded = "(IF \(rhs) > 0 THEN \(lhs) <= \(maximum) - (\(rhs)) "
                    + "ELSE IF \(rhs) < 0 THEN \(lhs) >= \(minimum) - (\(rhs)) ELSE TRUE)"
            }
            return "(IF (IF \(small) THEN TRUE ELSE \(guarded)) THEN \(cell("(\(lhs) \(op) \(rhs))")) "
                + "ELSE [site |-> \(site), operands |-> <<\(lhs), \(rhs)>>])"
        }

        let (factor, rest, mapped, product) = (binding(17), binding(18), binding(19), binding(20))
        let scaledRest = bind(factor, to: cell("2"), then:
            bind(rest, to: binding(16), then: checked("*", factor, rest, site: 1)))
        let combineBody = bind(mapped, to: binding(15), then:
            bind(product, to: scaledRest, then: checked("-", mapped, product, site: 2)))
        #expect(code[2] == "\(combine)(\(binding(15)), \(binding(16))) == \(combineBody)")

        let (item, left, right) = (binding(21), binding(22), binding(23))
        let overflow = action == "overflow"
        let mapping = bind(left, to: overflow ? cell(maximum) : item, then:
            bind(right, to: item, then: checked(overflow ? "+" : "*", left, right, site: 3)))
        #expect(code[3] == "\(map)(\(item)) == \(mapping)")

        let selector = try #require(code[4].firstMatch(of: #/ == \{(\w+) \\in /#), "\(code[4])").1
        let (input, selection, candidates, other) = (binding(24), binding(25), binding(26), binding(27))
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
