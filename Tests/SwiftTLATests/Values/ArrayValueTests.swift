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
    @Test("array configuration and native operations preserve ordinary Swift state and nominal members")
    func generatedArrays() throws {
        let row = try #require(TLAStateProjection.Token(validating: "row"))
        let scenarios = try ArrayValueMachine.scenarios()
        #expect(scenarios.count == 2)
        #expect(Set(scenarios.map(\.configuration.input)) == Set([[Int](), [2, 1, 2]]))
        for scenario in scenarios {
            var machine = try #require(scenario.initialMachines().first)
            let choices: [ArrayValueMachine.Choice] = machine.choices
            #expect(choices == [.one, .two, .one])
            let expected = scenario.configuration.input + [3]
            try machine.send(.adopt)
            #expect(machine.row == expected)
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: row)
                == .tuple(expected.map(TLAValue.int)))
            try machine.send(.remove)
            #expect(machine.row == Array(expected.dropFirst()))
            try machine.send(.select)
            #expect(machine.row == expected.dropFirst().filter { $0 != 2 })
            let graph = try scenario.explore(maximumStates: 20)
            #expect(graph.safetyViolations.isEmpty)
            #expect(graph.transitions.keys.contains(machine.snapshot))
            #expect(try checkedScenario(scenario, in: "ArrayValueFixtures.swift").checkNames == ["Shape"])
        }
    }

    @Test("an appended sequence element can be read by a later generated step")
    func appendedElementRead() throws {
        var machine = try ArrayAppendReadMachine(configuredWith: .init())
        #expect(machine.sequence.isEmpty)
        #expect(machine.result == 0)
        try machine.send(.push)
        #expect(machine.sequence == [42])
        try machine.send(.pop)
        #expect(machine.result == 42)

        let graph = try ReachabilityGraph(
            initialMachines: ArrayAppendReadMachine.initialMachines(), maximumStates: 10)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 3)
        #expect(graph.safetyViolations.isEmpty)
        let source = try String(contentsOf: testSourceFile("ArrayValueFixtures.swift"), encoding: .utf8)
        let exported = try checkedModel(source: source, declaration: "ArrayAppendReadMachine").exported()
        #expect(exported.tla.contains("result' = sequence[0 + 1]"))
    }

    @Test("sequence edits inside the array remove and keep the expected elements")
    func sequenceEditBounds() throws {
        let machines = try SequenceEditBoundsMachine.initialMachines()
        #expect(machines.count == 2)
        let valid = try #require(machines.first { $0.position == 1 })
        let removed = try #require(valid.successors(for: .remove).first)
        let prefix = try #require(valid.successors(for: .prefix).first)
        #expect(removed.row == [4])
        #expect(prefix.row == [4, 5])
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

    @Test("the head and tail operations of the formal runtime read a nonempty sequence")
    func emptySequenceOperations() throws {
        #expect(try _NativeMachineOperations.sequenceHead([4, 5]) == 4)
        #expect(try _NativeMachineOperations.sequenceTail([4, 5]) == [5])
    }
}

extension ArrayValueTests {
    @Test("Reversing the inputs exchanges which fold succeeds", arguments: [false, true])
    func firstOverflowInSequenceOrder(reversed: Bool) throws {
        var machine = try SequenceDirectionMachine(configuredWith: .init())
        try machine.send(reversed ? .prepareReversedOverflow : .prepareOverflow)
        try machine.send(reversed ? .sumLeft : .sumRight)
        #expect(machine.result == Int.max)
    }
}

#if os(macOS) || os(Linux)
extension ArrayValueTests {
    @Test("reading or editing outside an array stops the process")
    func outsideArrayStops() async {
        expectTrap(.index, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ArrayReadOutsideDomainMachine(configuredWith: .init())
            guard machine.sequence.isEmpty else { return }
            try atTrap { try machine.send(.read) }
        })
        expectTrap(.index, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard let invalid = try SequenceEditBoundsMachine.initialMachines()
                .first(where: { $0.position == 2 }) else { return }
            guard invalid.row.count == 2 else { return }
            try atTrap { try invalid.successors(for: .remove) }
        })
        expectTrap(.prefix, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard let invalid = try SequenceEditBoundsMachine.initialMachines()
                .first(where: { $0.position == 2 }) else { return }
            guard invalid.row.count == 2 else { return }
            try atTrap { try invalid.successors(for: .prefix) }
        })
    }

    @Test("a predicate that divides by a zero element stops the process")
    func zeroDivisorStops() async {
        expectTrap(.remainder, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ArrayPredicateSearchMachine(configuredWith: .init(input: [2, 0, -1, 1]))
            try atTrap { try machine.send(.search) }
        })
        expectTrap(.remainder, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ArrayPredicateSearchMachine(configuredWith: .init(input: [1, 0, -1]))
            try atTrap { try machine.send(.filter) }
        })
        expectTrap(.remainder, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ArrayPredicateSearchMachine(configuredWith: .init(input: [1, 0, -1]))
            try atTrap { try machine.send(.map) }
        })
    }

    @Test("a fold that overflows in its own traversal order stops the process")
    func foldOverflowStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try SequenceDirectionMachine(configuredWith: .init())
            _ = try machine.send(.prepareOverflow)
            guard machine.values == [Int.max, 1, -1] else { return }
            try atTrap { try machine.send(.sumLeft) }
        })
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try SequenceDirectionMachine(configuredWith: .init())
            _ = try machine.send(.prepareReversedOverflow)
            guard machine.values == [-1, 1, Int.max] else { return }
            try atTrap { try machine.send(.sumRight) }
        })
    }
}
#endif
