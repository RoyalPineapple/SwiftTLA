import Foundation
import ModelRunSupport
import Testing
import SwiftTLAExport
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ArrayValueTests {
    @Test("array search stops at the first matching element")
    func searchesInOrder() throws {
        // `1 % -1` is zero too, so -1 matches and the search stops before the zero divisor after it.
        for (input, expected) in [([], false), ([2, 2], false), ([2, 1, 0], true), ([2, -1, 0, 1], true)] {
            var machine = try ArrayPredicateSearchMachine.Machine.makeMachine(configuration: .init(input: input))
            try machine.send(.search)
            #expect(machine.state.found == expected)
            let predicate = input.expr.contains { divisor in 1 % divisor == 0 }
            #expect(try compiledValue(predicate.stateExpr) == .bool(expected))
        }

        // The formal search reaches the zero divisor before a match; the machine's search traps there (see below).
        let predicate = [2, 0, -1, 1].expr.contains { divisor in 1 % divisor == 0 }
        #expect(throws: EvalError.divisionByZero) { try compiledValue(predicate.stateExpr) }
    }

    @Test("array filtering and mapping retain order and duplicates")
    func transformsInOrder() throws {
        for (input, kept, flags) in [
            ([Int](), [Int](), [Bool]()),
            ([3, 1, 2, 1], [1, 1], [false, true, true])
        ] {
            var machine = try ArrayPredicateSearchMachine.Machine.makeMachine(configuration: .init(input: input))
            try machine.send(.filter)
            try machine.send(.map)
            #expect(machine.state.kept == kept)
            #expect(machine.state.matches == flags)
            let mapped = input.expr.filter { $0 != 2 }.map { 1 % $0 == 0 }
            #expect(try compiledValue(mapped.stateExpr) == .tuple(flags.map(TLAValue.bool)))
        }
    }

    @Test("injective choices compose directly with ordinary Swift array expressions")
    func injectiveSequenceUsesArray() {
        let values = Set<Int>([1, 2]).expr
        let sequence: Expr<[Int]> = InjectiveSequence(from: values)
        let appended: Expr<[Int]> = [0].expr.concatenating(sequence)
        #expect(sequence.stateExpr == .choose(
            .functionSet(.integerRange(.int(1), .cardinality(values.stateExpr)), values.stateExpr),
            "f", .operatorApplication(.reference("IsInjective", arity: 1), [.value(.variable("f"))])))
        #expect(appended.stateExpr == .tupleConcatenate([0].expr.stateExpr, sequence.stateExpr))
    }

    @Test("sequence domains and set expressions compose without collection adapters")
    func collectionComposition() throws {
        let domain: Expr<SetExpr<[Int]>> = Sequences(of: Set<Int>([1, 2]), lengths: 1...1)
        let values = Set<[Int]>([[1]]).expr
        let union: Expr<Set<[Int]>> = values.union(domain)
        let intersection: Expr<Set<[Int]>> = values.intersection(domain)
        let difference: Expr<Set<[Int]>> = values.subtracting(domain)
        #expect(try compiledValue(union.stateExpr) == .set([.tuple([.int(1)]), .tuple([.int(2)])]))
        #expect(try compiledValue(intersection.stateExpr) == .set([.tuple([.int(1)])]))
        #expect(try compiledValue(difference.stateExpr) == .set([]))
        #expect(try compiledValue(values.isSubset(of: domain).stateExpr) == .bool(true))
        #expect(try compiledValue(domain.isSubset(of: values).stateExpr) == .bool(false))
    }

    @Test("Swift arrays preserve ordered repeated values at the formal boundary")
    func preservesValues() throws {
        let values = [2, 1, 2]
        #expect(values.tlaValue == .tuple([.int(2), .int(1), .int(2)]))
        #expect([Int](formalValue: values.tlaValue) == values)
        #expect([Int](formalValue: .tuple([])) == [])
        #expect([Int](formalValue: .tuple([.string("2")])) == nil)
        #expect([Int](formalValue: .set([.int(2)])) == nil)
        let appended: Expr<[Int]> = values.expr.appending(3)
        let concatenated: Expr<[Int]> = values.expr.concatenating([3].expr)
        #expect(try compiledValue(appended.stateExpr) == .tuple([.int(2), .int(1), .int(2), .int(3)]))
        #expect(try compiledValue(concatenated.stateExpr) == compiledValue(appended.stateExpr))
        #expect(try compiledValue(values.expr.head().stateExpr) == .int(2))
        #expect(try compiledValue(values.expr.at(2.expr).stateExpr) == .int(1))
        #expect(try compiledValue(Fold(values.expr, startingWith: 0) { value, sum in value + sum }.stateExpr) == .int(5))
        let parser = ParserSession()
        let literal: ExprSyntax = "Array<Int>([2, 1, 2])"
        let parsed = try #require(parser.decodeTypedFacadeValue(literal, scope: .empty))
        #expect(try compiledValue(parsed) == .tuple([.int(2), .int(1), .int(2)]))
    }

    @Test("array configuration and native operations preserve ordinary Swift state and nominal members")
    func generatedArrays() throws {
        let row = try #require(TLAStateProjection.Token(validating: "row"))
        let scenarios = try ArrayValueMachine.scenarios()
        #expect(scenarios.count == 2)
        #expect(Set(scenarios.map(\.configuration.input)) == Set([[Int](), [2, 1, 2]]))
        for scenario in scenarios {
            var machine = try #require(scenario.initialMachines().first)
            let choices: [ArrayValueMachine.Choice] = machine.state.choices
            #expect(choices == [.one, .two, .one])
            let expected = scenario.configuration.input + [3]
            try machine.send(.adopt)
            #expect(machine.state.row == expected)
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: row)
                == .tuple(expected.map(TLAValue.int)))
            try machine.send(.remove)
            #expect(machine.state.row == Array(expected.dropFirst()))
            try machine.send(.select)
            #expect(machine.state.row == expected.dropFirst().filter { $0 != 2 })
            let graph = try scenario.explore(maximumStates: 20)
            #expect(graph.safetyViolations.isEmpty)
            #expect(graph.transitions.keys.contains(machine.snapshot))
            #expect(try checkedScenario(scenario, in: "ArrayValueFixtures.swift").checkNames == ["Shape"])
        }
    }

    @Test("an appended sequence element can be read by a later generated step")
    func appendedElementRead() throws {
        var machine = try ArrayAppendReadMachine.Machine.makeMachine()
        #expect(machine.state.sequence.isEmpty)
        #expect(machine.state.result == 0)
        try machine.send(.push)
        #expect(machine.state.sequence == [42])
        try machine.send(.pop)
        #expect(machine.state.result == 42)

        let graph = try ReachabilityGraph(
            initialMachines: ArrayAppendReadMachine.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 3)
        #expect(graph.safetyViolations.isEmpty)
        let source = try String(contentsOf: testSourceFile("ArrayValueFixtures.swift"), encoding: .utf8)
        let exported = try checkedModel(source: source, declaration: "ArrayAppendReadMachine").exported()
        #expect(exported.tla.contains("result' = sequence[0 + 1]"))
    }

    @Test("sequence edits inside the array remove and keep the expected elements")
    func sequenceEditBounds() throws {
        let machines = try SequenceEditBoundsMachine.Machine.initialMachines()
        #expect(machines.count == 2)
        let valid = try #require(machines.first { $0.state.position == 1 })
        let removed = try #require(valid.successors(for: .remove).first)
        let prefix = try #require(valid.successors(for: .prefix).first)
        #expect(removed.state.row == [4])
        #expect(prefix.state.row == [4, 5])
    }

    @Test("sequence reads use one-based indices and report the complete failure payload")
    func sequenceReadOperation() throws {
        let values = [4, 5]
        #expect(try _NativeMachineOperations.sequenceElement(values, at: 1) == 4)
        #expect(try _NativeMachineOperations.sequenceElement(values, at: 2) == 5)
        #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 0, count: 2)) {
            try _NativeMachineOperations.sequenceElement(values, at: 0)
        }
        #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 3, count: 2)) {
            try _NativeMachineOperations.sequenceElement(values, at: 3)
        }
    }

    @Test("an element replacement and a swap use one-based indices and fail outside the array like a read")
    func sequenceElementWrites() throws {
        let values = [4, 5, 6]
        #expect(try _NativeMachineOperations.sequenceReplacing(values, at: 1, with: 9) == [9, 5, 6])
        #expect(try _NativeMachineOperations.sequenceReplacing(values, at: 3, with: 9) == [4, 5, 9])
        #expect(try _NativeMachineOperations.sequenceSwapping(values, at: 1, and: 3) == [6, 5, 4])
        #expect(try _NativeMachineOperations.sequenceSwapping(values, at: 2, and: 2) == values)
        for index in 1...4 {
            var expected = values
            expected.insert(9, at: index - 1)
            #expect(try _NativeMachineOperations.sequenceInserting(values, at: index, value: 9) == expected)
        }
        for index in [0, 5] {
            #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: index, count: 4)) {
                try _NativeMachineOperations.sequenceInserting(values, at: index, value: 9)
            }
        }
        for index in [0, 4, -1] {
            #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: index, count: 3)) {
                try _NativeMachineOperations.sequenceReplacing(values, at: index, with: 9)
            }
            #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: index, count: 3)) {
                try _NativeMachineOperations.sequenceSwapping(values, at: 2, and: index)
            }
        }
        // The first index of a swap is checked before the second.
        #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 7, count: 3)) {
            try _NativeMachineOperations.sequenceSwapping(values, at: 7, and: 0)
        }

        // The reference evaluator gives the same values and the same failure.
        let row = StateExpr.tupleLiteral(values.map { .int($0) })
        #expect(try compiledValue(.tupleReplacing(row, .int(2), .int(9))) == .tuple([.int(4), .int(9), .int(6)]))
        #expect(try compiledValue(.tupleInserting(row, .int(1), .int(9))) == .tuple([.int(9), .int(4), .int(5), .int(6)]))
        #expect(try compiledValue(.tupleInserting(row, .int(4), .int(9))) == .tuple([.int(4), .int(5), .int(6), .int(9)]))
        #expect(throws: EvalError.indexOutOfBounds(5, 4)) { try compiledValue(.tupleInserting(row, .int(5), .int(9))) }
        #expect(try compiledValue(.tupleSwapping(row, .int(1), .int(3))) == .tuple([.int(6), .int(5), .int(4)]))
        #expect(throws: EvalError.indexOutOfBounds(4, 3)) { try compiledValue(.tupleReplacing(row, .int(4), .int(9))) }
        #expect(throws: EvalError.indexOutOfBounds(0, 3)) { try compiledValue(.tupleSwapping(row, .int(2), .int(0))) }
    }

    @Test("the head and tail operations of the formal runtime read a nonempty sequence")
    func emptySequenceOperations() throws {
        #expect(try _NativeMachineOperations.sequenceHead([4, 5]) == 4)
        #expect(try _NativeMachineOperations.sequenceTail([4, 5]) == [5])
    }
}

extension ArrayValueTests {
    @Test("reduce and foldRight agree with their written order, including empty input")
    func directionAndSeed() throws {
        for (input, left, right) in [([Int](), 10, 10), ([1, 2, 3], 4, -8)] {
            let ordinary = input.reduce(10) { $0 - $1 }
            #expect(ordinary == left)
            let forward = input.expr.reduce(10) { $0 - $1 }
            let backward = input.expr.foldRight(10) { $0 - $1 }
            #expect(try compiledValue(forward.stateExpr) == .int(left))
            #expect(try compiledValue(backward.stateExpr) == .int(right))
            let legacy = Fold(input.expr, startingWith: 10) { $0 - $1 }
            #expect(try compiledValue(legacy.stateExpr) == .int(right))
        }
        var machine = try SequenceDirectionMachine.Machine.makeMachine()
        try machine.send(.subtractLeft)
        #expect(machine.state.result == 4)
        try machine.send(.subtractRight)
        #expect(machine.state.result == -8)
    }

    @Test("Reversing the inputs exchanges which fold succeeds", arguments: [false, true])
    func firstOverflowInSequenceOrder(reversed: Bool) throws {
        var machine = try SequenceDirectionMachine.Machine.makeMachine()
        try machine.send(reversed ? .prepareReversedOverflow : .prepareOverflow)
        try machine.send(reversed ? .sumLeft : .sumRight)
        #expect(machine.state.result == Int.max)
    }
}

#if os(macOS) || os(Linux)
extension ArrayValueTests {
    @Test("reading or editing outside an array stops the process")
    func outsideArrayStops() async {
        expectTrap(.index, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ArrayReadOutsideDomainMachine.Machine.makeMachine()
            guard machine.state.sequence.isEmpty else { return }
            try atTrap { try machine.send(.read) }
        })
        expectTrap(.index, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard let invalid = try SequenceEditBoundsMachine.Machine.initialMachines()
                .first(where: { $0.state.position == 2 }) else { return }
            guard invalid.state.row.count == 2 else { return }
            try atTrap { try invalid.successors(for: .remove) }
        })
        expectTrap(.prefix, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard let invalid = try SequenceEditBoundsMachine.Machine.initialMachines()
                .first(where: { $0.state.position == 2 }) else { return }
            guard invalid.state.row.count == 2 else { return }
            try atTrap { try invalid.successors(for: .prefix) }
        })
    }

    @Test("a predicate that divides by a zero element stops the process")
    func zeroDivisorStops() async {
        expectTrap(.remainder, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ArrayPredicateSearchMachine.Machine.makeMachine(configuration: .init(input: [2, 0, -1, 1]))
            try atTrap { try machine.send(.search) }
        })
        expectTrap(.remainder, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ArrayPredicateSearchMachine.Machine.makeMachine(configuration: .init(input: [1, 0, -1]))
            try atTrap { try machine.send(.filter) }
        })
        expectTrap(.remainder, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ArrayPredicateSearchMachine.Machine.makeMachine(configuration: .init(input: [1, 0, -1]))
            try atTrap { try machine.send(.map) }
        })
    }

    @Test("a fold that overflows in its own traversal order stops the process")
    func foldOverflowStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try SequenceDirectionMachine.Machine.makeMachine()
            _ = try machine.send(.prepareOverflow)
            guard machine.state.values == [Int.max, 1, -1] else { return }
            try atTrap { try machine.send(.sumLeft) }
        })
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try SequenceDirectionMachine.Machine.makeMachine()
            _ = try machine.send(.prepareReversedOverflow)
            guard machine.state.values == [-1, 1, Int.max] else { return }
            try atTrap { try machine.send(.sumRight) }
        })
    }
}
#endif
