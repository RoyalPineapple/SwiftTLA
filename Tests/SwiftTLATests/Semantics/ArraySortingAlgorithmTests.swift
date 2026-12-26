import Foundation
import SortAlgorithmsExampleModel
import Testing
import UpstreamParity
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler

/// The source of the four models: the sort visualizer example, which the root package also builds.
private let fixtures = "../../Demo/Models/Sources/SortAlgorithms/SortModels.swift"

/// Every array over `values` with at most `maximumCount` elements.
private func arrays(over values: ClosedRange<Int>, maximumCount: Int) -> [[Int]] {
    var all: [[Int]] = [[]]
    var longest: [[Int]] = [[]]
    for _ in 0..<maximumCount {
        longest = longest.flatMap { array in values.map { array + [$0] } }
        all += longest
    }
    return all
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation<Machine>(in report: CheckReport<Machine>, terminates: Machine.Property) -> String? {
    guard case .exhausted(let graph) = report.outcome else { return report.description }
    return graph.temporalResults[terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// The four sorting models behind one interface, so each test names the behaviour once.
private enum Algorithm: String, CaseIterable, Sendable {
    case bubble = "BubbleSort"
    case insertion = "InsertionSort"
    case selection = "SelectionSort"
    case merge = "MergeSort"

    /// Runs the generated machine to its end. Returns the array it holds, the steps it took and its step limit.
    func sort(_ input: [Int]) throws -> (items: [Int], steps: Int, bound: Int) {
        switch self {
        case .bubble:
            var machine = try BubbleSort.Machine.makeMachine(configuration: .init(input: input))
            let bound = machine.configuration.stepBound
            let steps = try machine.runToCompletion(maximumSteps: bound)
            #expect(try machine.enabledActions() == [.Terminating])
            return (machine.state.items, steps, bound)
        case .insertion:
            var machine = try InsertionSort.Machine.makeMachine(configuration: .init(input: input))
            let bound = machine.configuration.stepBound
            let steps = try machine.runToCompletion(maximumSteps: bound)
            #expect(try machine.enabledActions() == [.Terminating])
            return (machine.state.items, steps, bound)
        case .selection:
            var machine = try SelectionSort.Machine.makeMachine(configuration: .init(input: input))
            let bound = machine.configuration.stepBound
            let steps = try machine.runToCompletion(maximumSteps: bound)
            #expect(try machine.enabledActions() == [.Terminating])
            return (machine.state.items, steps, bound)
        case .merge:
            var machine = try MergeSort.Machine.makeMachine(configuration: .init(input: input))
            let bound = machine.configuration.stepBound
            let steps = try machine.runToCompletion(maximumSteps: bound)
            #expect(try machine.enabledActions() == [.Terminating])
            #expect(machine.state.output.isEmpty)
            return (machine.state.items, steps, bound)
        }
    }

    /// Checks every reachable state of one input against every property of the model.
    func defect(for input: [Int], maximumStates: Int) throws -> String? {
        switch self {
        case .bubble:
            violation(in: try ArraySortingChecks.bubble("input", input: input)
                .checkReport(maximumStates: maximumStates), terminates: .terminates)
        case .insertion:
            violation(in: try ArraySortingChecks.insertion("input", input: input)
                .checkReport(maximumStates: maximumStates), terminates: .terminates)
        case .selection:
            violation(in: try ArraySortingChecks.selection("input", input: input)
                .checkReport(maximumStates: maximumStates), terminates: .terminates)
        case .merge:
            violation(in: try ArraySortingChecks.merge("input", input: input)
                .checkReport(maximumStates: maximumStates), terminates: .terminates)
        }
    }

    /// The exported TLA+ of one checked run, and the number of states the generated machine finds for it.
    func export(_ input: [Int]) throws -> (rendered: any GraphSpecification, states: Int) {
        switch self {
        case .bubble:
            let scenario = ArraySortingChecks.bubble("input", input: input)
            let graph = try scenario.explore(maximumStates: 100_000)
            #expect(graph.safetyViolations.isEmpty)
            return (try checkedScenario(scenario, in: fixtures), graph.transitions.count)
        case .insertion:
            let scenario = ArraySortingChecks.insertion("input", input: input)
            let graph = try scenario.explore(maximumStates: 100_000)
            #expect(graph.safetyViolations.isEmpty)
            return (try checkedScenario(scenario, in: fixtures), graph.transitions.count)
        case .selection:
            let scenario = ArraySortingChecks.selection("input", input: input)
            let graph = try scenario.explore(maximumStates: 100_000)
            #expect(graph.safetyViolations.isEmpty)
            return (try checkedScenario(scenario, in: fixtures), graph.transitions.count)
        case .merge:
            let scenario = ArraySortingChecks.merge("input", input: input)
            let graph = try scenario.explore(maximumStates: 100_000)
            #expect(graph.safetyViolations.isEmpty)
            return (try checkedScenario(scenario, in: fixtures), graph.transitions.count)
        }
    }

    func executionReport() throws -> MachineExecutionReport {
        func report<Model>(_ model: Model.Type) throws -> MachineExecutionReport {
            try compiledFixture(model, in: fixtures).executionReport
        }
        return switch self {
        case .bubble: try report(BubbleSort.self)
        case .insertion: try report(InsertionSort.self)
        case .selection: try report(SelectionSort.self)
        case .merge: try report(MergeSort.self)
        }
    }
}

struct ArraySortingAlgorithmTests {
    @Test("a run to completion leaves the array in the order plain Swift sorts it, on fixed inputs",
          arguments: Algorithm.allCases)
    fileprivate func sortsFixedInputs(algorithm: Algorithm) throws {
        let inputs: [[Int]] = [
            [], [7], [1, 2], [2, 1], [3, 3, 3], [1, 2, 3, 4, 5], [5, 4, 3, 2, 1], [2, 1, 2, 1, 2],
            [0, -1, 0, -1, 5, -7], [.max, 0, .min, 0, .max], [9, 8, 7, 1, 2, 3, 6, 5, 4]
        ]
        for input in inputs {
            let result = try algorithm.sort(input)
            #expect(result.items == input.sorted(), "\(algorithm.rawValue) \(input)")
            #expect(result.steps <= result.bound)
        }
    }

    @Test("a run to completion leaves the array in the order plain Swift sorts it, on seeded random inputs",
          arguments: Algorithm.allCases)
    fileprivate func sortsSeededRandomInputs(algorithm: Algorithm) throws {
        var generator = SeededGenerator(state: 0x5EED_50B7)
        // Small value ranges repeat values. Counts cover lengths that are and are not powers of two.
        for _ in 0..<200 {
            let maximum = Int.random(in: 0...20, using: &generator)
            let count = Int.random(in: 0...33, using: &generator)
            let input = (0..<count).map { _ in Int.random(in: -maximum...maximum, using: &generator) }
            let result = try algorithm.sort(input)
            #expect(result.items == input.sorted(), "\(algorithm.rawValue) \(input)")
            #expect(result.steps <= result.bound)
        }
        // One input far larger than any checked input.
        let large = (0..<300).map { _ in Int.random(in: 0...1_000, using: &generator) }
        #expect(try algorithm.sort(large).items == large.sorted())
    }

    @Test("a check of every array of up to four values from three finds no violation and every run ends",
          arguments: Algorithm.allCases)
    fileprivate func checksEverySmallInput(algorithm: Algorithm) throws {
        let inputs = arrays(over: 0...2, maximumCount: 4)
        // 1 empty array, then 3, 9, 27 and 81.
        #expect(inputs.count == 121)
        for input in inputs {
            let defect = try algorithm.defect(for: input, maximumStates: 512)
            #expect(defect == nil, "\(algorithm.rawValue) \(input)")
        }
    }

    @Test("every sorting model can run to completion")
    func reportsExecution() throws {
        for algorithm in Algorithm.allCases {
            let report = try algorithm.executionReport()
            #expect(report.runToCompletion == .available, "\(algorithm.rawValue)")
        }
    }

    @Test("the exported TLA+ replaces one element and exchanges two with EXCEPT on the array")
    func exportsElementWrites() throws {
        func module(_ algorithm: Algorithm) throws -> String {
            let rendered = try algorithm.export([2, 1, 3]).rendered
            let bundle = try rendered.tlaBundle(checking: rendered.checkNames, checkDeadlock: true)
            return bundle.files.map(\.tla).joined(separator: "\n")
        }
        // A swap reads each element from the original array, even after the first write.
        for (algorithm, first, second) in [(Algorithm.bubble, "cursor - 1", "cursor"),
                                          (.insertion, "cursor - 2", "cursor - 1"),
                                          (.selection, "start - 1", "smallest - 1")] {
            let swap = try module(algorithm)
            #expect(swap.contains("LET leftIndex == \(first) IN LET rightIndex == \(second) IN"))
            #expect(swap.contains("[[items EXCEPT ![rightIndex + 1] = items[leftIndex + 1]] EXCEPT ![leftIndex + 1] = items[rightIndex + 1]]"))
            let bounds = try #require(swap.split(separator: "\n").first { $0.contains("_defined ==") && $0.contains("leftIndex") })
            let left = try #require(bounds.range(of: #"leftIndex \in 0..Len(items) - 1"#))
            let right = try #require(bounds.range(of: #"rightIndex \in 0..Len(items) - 1"#))
            #expect(left.lowerBound < right.lowerBound)
        }
        let merge = try module(.merge)
        #expect(merge.contains("[items EXCEPT ![copied - 1 + 1] = output[copied - low + 1]]"))
        let check = try #require(merge.split(separator: "\n").first { $0.hasPrefix("copyOne_defined ==") })
        let read = try #require(check.range(of: #"copied - low \in 0..Len(output) - 1"#))
        let write = try #require(check.range(of: #"copied - 1 \in 0..Len(items) - 1"#))
        #expect(read.lowerBound < write.lowerBound)
    }

    @Test("TLC checks each exported sorting model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: Algorithm.allCases)
    fileprivate func tlcFindsTheStatesTheGeneratedMachineFinds(algorithm: Algorithm) throws {
        let (rendered, states) = try algorithm.export([3, 1, 2, 1])
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "array-sorting-\(algorithm.rawValue)")
        #expect(distinct == states, "TLC and the generated machine disagree on the state count\n\(stdout)")
        print("\(algorithm.rawValue): generated machine \(states) states, TLC \(distinct)")
    }
}
