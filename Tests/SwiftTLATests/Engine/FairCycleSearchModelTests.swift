@testable import SwiftTLA
import Testing

/// The generated fair cycle search finds the cycle the hand-written search found, that cycle is the shortest fair
/// closed walk in order when every walk is listed, and the model keeps its invariants and ends on small inputs.
struct FairCycleSearchModelTests {
    @Test("a run finds the cycle the hand-written search found, on seeded random problems")
    func agreesWithTheHandWrittenSearch() throws {
        var generator = SeededGenerator(state: 0xFA12_C7C1)
        for _ in 0..<1_500 {
            let problem = FairCycleProblem.random(nodes: 6, conditions: 3, using: &generator)
            #expect(try generatedFairCycle(problem) == handWrittenFairCycle(problem), "\(problem)")
        }
    }

    @Test("the cycle found is the first shortest fair closed walk when every walk is listed")
    func isTheShortestFairWalkInOrder() throws {
        var generator = SeededGenerator(state: 0x5EED_FA1C)
        for _ in 0..<600 {
            let problem = FairCycleProblem.random(nodes: 3, conditions: 2, using: &generator)
            let found = try generatedFairCycle(problem)
            let listed = enumeratedFairCycle(problem, limit: 6)
            if let listed {
                #expect(found == listed, "\(problem)")
            } else {
                #expect(found.map { $0.ranks.count > 6 } ?? true, "\(problem)")
            }
        }
    }

    @Test("a stutter at the root is the cycle when nothing is enabled there and nothing is required")
    func stutterIsTheShortestCycle() throws {
        let problem = FairCycleProblem(
            edges: [[.init(target: 2, rank: 1, takes: [true]), .init(target: 1, rank: 2, takes: [false])],
                    [.init(target: 1, rank: 1, takes: [false]), .init(target: 2, rank: 2, takes: [false])]],
            strong: [false], enabled: [[false], [true]], required: [], root: 1)
        #expect(try generatedFairCycle(problem) == FoundFairCycle(nodes: [1, 1], ranks: [2]))
    }

    @Test("a strong condition enabled on the cycle must be taken on it")
    func strongConditionNeedsItsAction() throws {
        // 1 -> 2 -> 1 enables the action in 2 without taking it; 1 -> 3 -> 1 takes it.
        let problem = FairCycleProblem(
            edges: [[.init(target: 2, rank: 1, takes: [false]), .init(target: 3, rank: 2, takes: [true])],
                    [.init(target: 1, rank: 1, takes: [false])],
                    [.init(target: 1, rank: 1, takes: [false])]],
            strong: [true], enabled: [[false], [true], [true]], required: [], root: 1)
        #expect(try generatedFairCycle(problem) == FoundFairCycle(nodes: [1, 3, 1], ranks: [2, 1]))
    }

    @Test("with no fair cycle the run ends without one")
    func noFairCycle() throws {
        let problem = FairCycleProblem(
            edges: [[.init(target: 1, rank: 2, takes: [false])]], strong: [false], enabled: [[true]],
            required: [], root: 1)
        #expect(try generatedFairCycle(problem) == nil)
    }

    @Test("the full configuration key works for more fairness conditions than fit in a packed integer")
    func manyFairnessConditions() throws {
        let count = 64
        let problem = FairCycleProblem(edges: [[.init(target: 1, rank: 1, takes: Array(repeating: true, count: count))]],
            strong: Array(repeating: true, count: count), enabled: [Array(repeating: true, count: count)],
            required: [], root: 1)
        #expect(try generatedFairCycle(problem) == FoundFairCycle(nodes: [1, 1], ranks: [1]))
    }

    @Test("the claims detect bad root status, a later completion, and the wrong returned edge")
    func rejectsCorruptedFairCycle() throws {
        // Both explicit self edges complete a fair cycle. Enumerating in reverse rank order exercises replacement.
        let problem = FairCycleProblem(edges: [[.init(target: 1, rank: 2, takes: [true]),
                                                .init(target: 1, rank: 1, takes: [true]),
                                                .init(target: 1, rank: 3, takes: [false])]],
                                       strong: [true], enabled: [[true]], required: [], root: 1)
        let configuration = problem.configuration
        var machine = try FairCycleSearch.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(machine.state.bestEdge == 2)

        var badRoot = machine.state
        badRoot.status[0] = 0
        let root = FairCycleSearch.Machine._machineForRefinement(badRoot, configuration: configuration)
        #expect(try root.violatedInvariants(checking: [.startsWithTheRootConfiguration], atLevel: 1)
            == [.startsWithTheRootConfiguration])

        var later = machine.state
        later.bestEdge = 1
        later.cycleEdges = [1]
        let wrongCompletion = FairCycleSearch.Machine._machineForRefinement(later, configuration: configuration)
        #expect(try wrongCompletion.violatedInvariants(checking: [.expandedEdgesAreAccountedFor], atLevel: 1)
            == [.expandedEdgesAreAccountedFor])

        var wrongOutput = machine.state
        wrongOutput.cycleEdges = [1]
        let wrongCycle = FairCycleSearch.Machine._machineForRefinement(wrongOutput, configuration: configuration)
        #expect(try wrongCycle.violatedInvariants(checking: [.finishedCycleIsTheKeptCompletion], atLevel: 1)
            == [.finishedCycleIsTheKeptCompletion])

        var unfairOutput = machine.state
        unfairOutput.cycleEdges = [3]
        let unfairCycle = FairCycleSearch.Machine._machineForRefinement(unfairOutput, configuration: configuration)
        #expect(try unfairCycle.violatedInvariants(checking: [.finishedCycleIsFairByDefinition], atLevel: 1)
            == [.finishedCycleIsFairByDefinition])
    }

    @Test("an equal-length but later predecessor and a longer completion violate the shortest-cycle claims")
    func rejectsLaterPathAndLongerCompletion() throws {
        let diamond = FairCycleProblem(edges: [[.init(target: 3, rank: 1, takes: [false]),
                                                .init(target: 2, rank: 1, takes: [false])],
                                               [.init(target: 4, rank: 1, takes: [false])],
                                               [.init(target: 4, rank: 1, takes: [false])],
                                               [.init(target: 1, rank: 1, takes: [true])]],
                                       strong: [true], enabled: Array(repeating: [true], count: 4), required: [], root: 1)
        let configuration = diamond.configuration
        var machine = try FairCycleSearch.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(machine.state.cycle == [1, 2, 4, 1])
        var later = machine.state
        let four = try #require(later.node.firstIndex(of: 4))
        let three = try #require(later.node.firstIndex(of: 3))
        later.parent[four] = three + 1
        later.parentEdge[four] = 4
        let wrongParent = FairCycleSearch.Machine._machineForRefinement(later, configuration: configuration)
        #expect(try wrongParent.violatedInvariants(checking: [.expandedEdgesAreAccountedFor], atLevel: 1)
            == [.expandedEdgesAreAccountedFor])

        let direct = FairCycleProblem(edges: [[.init(target: 2, rank: 1, takes: [false]),
                                               .init(target: 1, rank: 1, takes: [true])],
                                              [.init(target: 1, rank: 1, takes: [true])]],
                                      strong: [true], enabled: [[true], [true]], required: [], root: 1).configuration
        var shortest = try FairCycleSearch.Machine.makeMachine(configuration: direct)
        _ = try shortest.runToCompletion(maximumSteps: direct.stepBound)
        #expect(try shortest.violatedInvariants(atLevel: 1).isEmpty)
        var longer = shortest.state
        longer.bestParent = 2
        longer.bestEdge = 3
        let wrongLength = FairCycleSearch.Machine._machineForRefinement(longer, configuration: direct)
        #expect(try wrongLength.violatedInvariants(checking: [.keptCompletionIsShortest], atLevel: 1)
            == [.keptCompletionIsShortest])
    }

    @Test("claims detect early termination before a winning level or an unsuccessful search is fully expanded")
    func rejectsIncompleteSearch() throws {
        let edges: [[FairCycleProblem.Edge]] = [[.init(target: 2, rank: 1, takes: [false]),
                                               .init(target: 3, rank: 1, takes: [false])],
                                              [.init(target: 1, rank: 1, takes: [true])],
                                              [.init(target: 1, rank: 1, takes: [true])]]
        let problem = FairCycleProblem(edges: edges, strong: [true], enabled: [[true], [true], [true]],
                                       required: [], root: 1)
        let configuration = problem.configuration
        var machine = try FairCycleSearch.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        var cursor = machine.state
        cursor.current = 0
        let wrongCursor = FairCycleSearch.Machine._machineForRefinement(cursor, configuration: configuration)
        #expect(try wrongCursor.violatedInvariants(checking: [.queueCursorsAreValid], atLevel: 1)
            == [.queueCursorsAreValid])
        var incomplete = machine.state
        incomplete.head = 2
        let unfinishedLevel = FairCycleSearch.Machine._machineForRefinement(incomplete, configuration: configuration)
        #expect(try unfinishedLevel.violatedInvariants(checking: [.foundExpandedTheWinningLevel], atLevel: 1)
            == [.foundExpandedTheWinningLevel])

        let noCycle = FairCycleProblem(edges: [[.init(target: 1, rank: 1, takes: [false])]],
                                       strong: [true], enabled: [[true]], required: [], root: 1).configuration
        var unsuccessful = try FairCycleSearch.Machine.makeMachine(configuration: noCycle)
        _ = try unsuccessful.runToCompletion(maximumSteps: noCycle.stepBound)
        #expect(try unsuccessful.violatedInvariants(atLevel: 1).isEmpty)
        var skipped = unsuccessful.state
        skipped.head = 0
        let earlyExit = FairCycleSearch.Machine._machineForRefinement(skipped, configuration: noCycle)
        #expect(try earlyExit.violatedInvariants(checking: [.notFoundMeansNoFairCycle], atLevel: 1)
            == [.notFoundMeansNoFairCycle])
    }

    @Test("the model keeps its invariants and always ends on small problems")
    func modelHoldsItsClaims() throws {
        var generator = SeededGenerator(state: 0xC1A1_0001)
        for _ in 0..<40 {
            let problem = FairCycleProblem.random(nodes: 3, conditions: 2, using: &generator)
            let report = try FairCycleSearch.Machine.ValidationScenario.run(
                "fair cycle", configuration: problem.configuration,
                checking: Set(FairCycleSearch.Machine.Property.allCases)).checkReport(maximumStates: 100_000)
            guard case .exhausted(let reached) = report.outcome else {
                Issue.record("\(problem): \(report.description)")
                continue
            }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied, "\(problem)")
        }
    }
}
