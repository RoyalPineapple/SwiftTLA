import Foundation
import SwiftTLA
import SwiftTLAMacros
import SwiftTLAExport
import SwiftTLAGateCore
import SwiftTLAIntegerEncoding
import ModelRunSupport
import Testing

struct StandardFoldLibraryTests {
    @Test("The linked fold chooses from the remaining set and evaluates each mapping before descending")
    func checkedFoldOrder() throws {
        var machine = try StandardFoldLibraryModel.Machine.makeMachine()
        try machine.send(.fold)
        #expect(machine.state.total == -35)
        try machine.send(.empty)
        #expect(machine.state.total == 5)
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
        let file = testSourceFile("StandardFoldLibraryFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let model = try checkedModel(source: source, declaration: "StandardFoldLibraryModel", file: file.path)
        let exported = try model.exported()
        let lines = exported.tla.split(whereSeparator: \.isNewline)
        let seed = ConfiguredInteger.literal(5)
        let factor = ConfiguredInteger.literal(2)
        var helpers = Set<String>()
        for action in ["fold", "empty", "overflow"] {
            let start = try #require(lines.firstIndex(of: Substring("\(action) ==")))
            let write = try #require(lines.dropFirst(start + 1).first)
            let call = try #require(write.firstMatch(of: #/total' = (\w+)\(/#))
            let helper = String(call.1)
            #expect(helpers.insert(helper).inserted)
            let input = action == "empty" ? "{}" : "elements"
            #expect(write.hasSuffix("total' = \(helper)(\(seed), \(input))"))
            #expect(lines.contains(Substring("\(action)_defined == \(helper)_defined(\(seed), \(input))")))
            func definition(_ part: String) throws -> Substring {
                try #require(lines.first { $0.hasPrefix("\(helper)\(part)(") })
            }
            let entry = try definition("")
            let collection = try #require(entry.firstMatch(of: #/\(base, (\w+)\)/#)).1
            #expect(entry.hasSuffix(" == \(helper)_iter(\(collection), base, \(collection))"))
            let loop = try definition("_iter")
            let binding = try #require(loop.firstMatch(of: #/IF ~(\w+) = \{\} THEN LET (\w+) == /#))
            let remaining = binding.1
            let selected = binding.2
            let rest = "\(remaining) \\ {\(selected)}"
            #expect(loop.contains("\(helper)_choose(\(remaining)) IN \(helper)_combine(\(helper)_mapping(\(selected)), "))
            let captured = try #require(loop.firstMatch(of: #/^\w+\(\w+, base, (\w+)\) == /#)).1
            let recurse = "\(helper)_iter(\(rest), base, \(captured))"
            #expect(loop.contains("IF Cardinality(\(rest)) < Cardinality(\(remaining)) THEN \(recurse)"))
            #expect(loop.hasSuffix("ELSE base"))
            let checks = try definition("_iter_defined")
            let mapping = try #require(checks.range(of: "\(helper)_mapping_defined(\(selected))"))
            let descent = try #require(checks.range(of: "\(helper)_iter_defined(\(rest)"))
            let combination = try #require(checks.range(of: "\(helper)_combine_defined("))
            #expect(mapping.upperBound < descent.lowerBound && descent.upperBound < combination.lowerBound)
            let choose = try definition("_choose_defined")
            #expect(choose.contains(action == "empty" ? ": TRUE}" : "__SwiftIntGreaterEqual("))
            let expected = action == "overflow"
                ? "__SwiftIntCanAdd(\(ConfiguredInteger.literal(Int.max)), argument0)"
                : "__SwiftIntCanMultiply(argument0, argument0)"
            #expect(try definition("_mapping_defined").hasSuffix(" == " + expected))
            #expect(try definition("_combine").hasSuffix(" == __SwiftIntSubtract(argument0, __SwiftIntMultiply(\(factor), argument1))"))
            #expect(try definition("_combine_defined").contains("__SwiftIntCanSubtract("))
        }
    }

    @Test("Local recursion shadows the member helper and uses its own value argument")
    func preservesLocalFoldShadowing() throws {
        var machine = try LocalFoldShadowModel.Machine.makeMachine()
        try machine.send(.fold)
        #expect(machine.state.total == 6)

        let file = testSourceFile("LocalFoldShadowFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        // The native trap above detects a wrong dispatch. The source reader checks even
        // unreachable helpers, so exercise its diagnostic and a second, total sentinel.
        let refusal = Gate.check(source: source, file: file.path)
        #expect(refusal.diagnostics.contains { $0.message.contains("fatalError") })
        let sentinel = #"fatalError("The member helper is hidden by the local declaration")"#
        try #require(source.components(separatedBy: sentinel).count == 2)
        let control = source.replacingOccurrences(of: sentinel, with: "return -99")
        let module = try checkedModel(source: control, declaration: "LocalFoldShadowModel").exported()
        #expect(module.tla.contains("iter(value) == -99"))
        #expect(module.tla.contains("RECURSIVE fold_iter(_, _)"))
        #expect(module.tla.contains("fold_iter(value - 1, value_captured)"))
        #expect(module.tla.contains("fold_(value) == fold_iter(value, value)"))
        #expect(module.tla.contains("total' = fold_(input)"))
    }
}

// An overflow in the fold's mapping stops the program, as it does in the app.
#if os(macOS) || os(Linux)
extension StandardFoldLibraryTests {
    @Test("a fold whose mapping overflows stops the process")
    func overflowingFoldStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try StandardFoldLibraryModel.Machine.makeMachine()
            guard machine.state.elements == [1, 2, 3] else { return }
            try atTrap { try machine.send(.overflow) }
        })
    }
}
#endif
