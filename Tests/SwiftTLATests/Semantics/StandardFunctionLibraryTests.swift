import SwiftTLAGateCore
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
        let checked = try CheckedTurn(machine: PointwiseFunctionModel.Machine.self, in: "StandardFunctionLibraryFixtures.swift")
        let tla = checked.bundle.tla
        #expect(tla.contains("FunctionOperators_pointwise_combine(argument0, argument1) == argument0 - argument1"))
        #expect(tla.contains("FunctionOperators_pointwise(left2, right2) == [key \\in DOMAIN left2 |-> "
            + "FunctionOperators_pointwise_combine(left2[key], right2[key])]"))
        #expect(tla.contains("key \\in DOMAIN left2 /\\ key \\in DOMAIN right2"))
        #expect(tla.contains("FunctionOperators_restrict(function, domain) == [key3 \\in domain |-> function[key3]]"))
        #expect(tla.contains("FunctionOperators_range(function) == {function[key2] : key2 \\in DOMAIN function}"))
        #expect(tla.contains("result' = FunctionOperators_pointwise(left, right)"))
    }

    @Test("The two dictionaries must agree on their key type before the callback runs")
    func mismatchedKeyTypes() {
        let result = Gate.check(source: """
            @TLAModel struct CrossedDomains {
                private(set) var left: [Int: Int] = [1: 2]
                private(set) var right: [String: Int] = ["1": 3]
                @Action mutating func combine() {
                    left = FunctionOperators.pointwise(left, right) { first, second in first - second }
                }
            }
            """, file: "CrossedDomains.swift")
        #expect(result.diagnostics.contains { $0.message == "Every `Key` must have the same type." })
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

        let checked = try CheckedTurn(machine: StandardUtilityModel.Machine.self, in: "StandardFunctionLibraryFixtures.swift")
        let tla = checked.bundle.tla
        #expect(tla.contains("CollectionOperators_sequenceToSet(sequence) == {sequence[i] : i \\in DOMAIN sequence}"))
        #expect(tla.contains("CollectionOperators_last(sequence) == sequence[Len(sequence) - 1 + 1]"))
        #expect(tla.contains("image' = CollectionOperators_sequenceToSet(items)"))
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

        let checked = try CheckedTurn(machine: LinkedLexicographicOrderModel.Machine.self, in: "StandardFunctionLibraryFixtures.swift")
        let lines = checked.bundle.tla.split(separator: "\n")
        let recursive = "ZeroBasedSequenceOperators_isLexLeq"
        let entry = "ZeroBasedSequenceOperators_lexicographicallyPrecedesOrEquals"
        let declaration = try #require(lines.firstIndex { $0 == "RECURSIVE \(recursive)(_, _, _)" })
        let definition = try #require(lines.firstIndex { $0.hasPrefix("\(recursive)(left3, right3, index) == ") })
        #expect(declaration < definition)
        let recursiveBody = lines[definition]
        #expect(recursiveBody.contains("left3[index]"))
        #expect(recursiveBody.contains("right3[index]"))
        #expect(recursiveBody.contains("\(recursive)(left3, right3, index + 1)"))
        #expect(lines.contains { $0 == "\(entry)(left2, right2) == \(recursive)(left2, right2, 0)" })
        #expect(checked.bundle.tla.contains("ordered' = \(entry)(left, right)"))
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
