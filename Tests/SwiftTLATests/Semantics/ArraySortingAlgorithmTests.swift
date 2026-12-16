import Foundation
import SortAlgorithmsExampleModel
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The source of the four models: the sort visualizer example, which the root package also builds.
private let fixtures = "../../Examples/ApplePlatformExamples/Sources/SortAlgorithms/SortModels.swift"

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
    func export(_ input: [Int]) throws -> (rendered: RenderedSpecification, states: Int) {
        switch self {
        case .bubble:
            let scenario = ArraySortingChecks.bubble("input", input: input)
            let graph = try scenario.explore(maximumStates: 100_000)
            #expect(graph.safetyViolations.isEmpty)
            return (try compiledFixture(BubbleSort.self, in: fixtures).render(validation: scenario), graph.transitions.count)
        case .insertion:
            let scenario = ArraySortingChecks.insertion("input", input: input)
            let graph = try scenario.explore(maximumStates: 100_000)
            #expect(graph.safetyViolations.isEmpty)
            return (try compiledFixture(InsertionSort.self, in: fixtures).render(validation: scenario), graph.transitions.count)
        case .selection:
            let scenario = ArraySortingChecks.selection("input", input: input)
            let graph = try scenario.explore(maximumStates: 100_000)
            #expect(graph.safetyViolations.isEmpty)
            return (try compiledFixture(SelectionSort.self, in: fixtures).render(validation: scenario), graph.transitions.count)
        case .merge:
            let scenario = ArraySortingChecks.merge("input", input: input)
            let graph = try scenario.explore(maximumStates: 100_000)
            #expect(graph.safetyViolations.isEmpty)
            return (try compiledFixture(MergeSort.self, in: fixtures).render(validation: scenario), graph.transitions.count)
        }
    }

    func executionReport() throws -> MachineExecutionReport {
        func report<Model>(_ model: Model.Type) throws -> MachineExecutionReport {
            let program = try compiledFixture(model, in: fixtures).program
            return SwiftBackend.executionReport(
                for: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: String(describing: model))))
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

    @Test("every sorting model can run to completion, and each step that writes the array writes it in place")
    func reportsExecution() throws {
        let inPlace: [Algorithm: [String]] = [
            .bubble: ["swap"], .insertion: ["slide"], .selection: ["place"],
            .merge: ["takeLeft", "takeRight", "copyOne"]
        ]
        for algorithm in Algorithm.allCases {
            let report = try algorithm.executionReport()
            #expect(report.runToCompletion == .available, "\(algorithm.rawValue)")
            for action in report.actions {
                // The compiler adds the action that ends the algorithm.
                guard action.name != "Terminating" else { continue }
                let expected: MachineExecutionReport.StepPath = inPlace[algorithm]?.contains(action.name) == true
                    ? .inPlace : .straightLine(commitsInPlace: true)
                #expect(action.path == expected, "\(algorithm.rawValue).\(action.name)")
            }
        }
    }

    @Test("the exported TLA+ replaces one element and exchanges two with EXCEPT on the array")
    func exportsElementWrites() throws {
        func module(_ algorithm: Algorithm) throws -> String {
            let rendered = try algorithm.export([2, 1, 3]).rendered
            let bundle = try rendered.tlaBundle(checking: rendered.checkNames, checkDeadlock: true)
            return bundle.files.map(\.tla).joined(separator: "\n")
        }
        // A swap is one EXCEPT with two updates. Each new value reads the array before the step.
        let bubble = try module(.bubble)
        let first = "((cursor - 1) + 1)"
        let second = "(cursor + 1)"
        let bubbleSwap = "[items EXCEPT ![\(first)] = items[\(second)], ![\(second)] = items[\(first)]]"
        #expect(bubble.contains(bubbleSwap))
        // Check the swap's two failure operators inside the surrounding checked arithmetic.
        // An out-of-bounds second index is reported only after the first index is found in the array.
        let bubbleLines = bubble.split(separator: "\n")
        let swapFailures = bubbleLines.filter {
            $0.hasPrefix("__SwiftTLASequenceIndexOutOfBoundsFailure") && $0.contains(#"pc = "swap""#)
        }
        try #require(swapFailures.count == 2)
        let firstOutOfBounds = "~((\(first) \\in DOMAIN (items)))"
        let secondOutOfBounds = "~((\(second) \\in DOMAIN (items)))"
        #expect(swapFailures[0].contains("THEN \(firstOutOfBounds) ELSE FALSE)"))
        #expect(!swapFailures[0].contains(secondOutOfBounds))
        #expect(swapFailures[1].contains("(IF (\(first) \\in DOMAIN (items)) THEN \(secondOutOfBounds) ELSE FALSE)"))
        for (failure, index) in zip(swapFailures, [first, second]) {
            let failureName = failure.prefix { $0 != " " }
            let operandsName = failureName.replacingOccurrences(of: "Failure", with: "Operands")
            #expect(bubbleLines.contains { $0 == "\(operandsName) == <<\(index), Len(items)>>" })
        }
        #expect(try module(.insertion).contains(
            "[items EXCEPT ![((cursor - 2) + 1)] = items[\(first)], ![\(first)] = items[((cursor - 2) + 1)]]"))
        let selectionLeft = "((start - 1) + 1)"
        let selectionRight = "((smallest - 1) + 1)"
        #expect(try module(.selection).contains(
            "[items EXCEPT ![\(selectionLeft)] = items[\(selectionRight)], ![\(selectionRight)] = items[\(selectionLeft)]]"))
        // A replacement is one EXCEPT with one update. The read of the new value is checked before the written index.
        let merge = try module(.merge)
        let write = "((copied - 1) + 1)"
        let read = "((copied - low) + 1)"
        let mergeWrite = "[items EXCEPT ![\(write)] = output[\(read)]]"
        #expect(merge.contains(mergeWrite))
        let failure = try #require(merge.split(separator: "\n").first { line in
            line.hasPrefix("__SwiftTLASequenceIndexOutOfBoundsFailure") && line.contains("~((\(write) \\in DOMAIN (items)))")
        })
        let reachedRead = try #require(failure.range(of: "\(read) \\in DOMAIN (output)"))
        let failedWrite = try #require(failure.range(of: "~((\(write) \\in DOMAIN (items)))"))
        #expect(reachedRead.lowerBound < failedWrite.lowerBound)

        // The authored PlusCal binds the new array under a guard that each index is in the array.
        let mergePlusCal = try Algorithm.merge.export([2, 1, 3]).rendered.plusCalBundle().root.tla
        #expect(mergePlusCal.contains("= \(mergeWrite)) {"))
        #expect(mergePlusCal.contains("(IF (\(write) \\in DOMAIN (items)) THEN TRUE ELSE FALSE)"))
        let bubblePlusCal = try Algorithm.bubble.export([2, 1, 3]).rendered.plusCalBundle().root.tla
        #expect(bubblePlusCal.contains("= \(bubbleSwap)) {"))
        #expect(bubblePlusCal.contains(
            "(IF (\(first) \\in DOMAIN (items)) THEN (IF (\(second) \\in DOMAIN (items)) THEN TRUE ELSE FALSE) ELSE FALSE)"))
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
