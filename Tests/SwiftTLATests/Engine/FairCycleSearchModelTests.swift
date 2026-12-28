@_spi(Checking) @testable import SwiftTLA
@testable import struct SwiftTLAEngineModels.FairCycleSearchSelfCheck
import Testing

struct FairCycleSearchModelTests {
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
        let machine = try completedSearch(configuration)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(machine.state.bestEdge == 2)

        var badRoot = machine.state
        badRoot.status[0] = 0
        let root = try FairCycleSearch.Machine._machineForRefinement(
            badRoot, carrying: machine.snapshot._swiftTLACarried)
        #expect(try root.violatedInvariants(checking: [.startsWithTheRootConfiguration], atLevel: 1)
            == [.startsWithTheRootConfiguration])

        var later = machine.state
        later.bestEdge = 1
        later.cycleEdges = [1]
        let wrongCompletion = try FairCycleSearch.Machine._machineForRefinement(
            later, carrying: machine.snapshot._swiftTLACarried)
        #expect(try wrongCompletion.violatedInvariants(checking: [.expandedEdgesAreAccountedFor], atLevel: 1)
            == [.expandedEdgesAreAccountedFor])

        var wrongOutput = machine.state
        wrongOutput.cycleEdges = [1]
        let wrongCycle = try FairCycleSearch.Machine._machineForRefinement(
            wrongOutput, carrying: machine.snapshot._swiftTLACarried)
        #expect(try wrongCycle.violatedInvariants(checking: [.finishedCycleIsTheKeptCompletion], atLevel: 1)
            == [.finishedCycleIsTheKeptCompletion])

        var unfairOutput = machine.state
        unfairOutput.cycleEdges = [3]
        let unfairCycle = try FairCycleSearch.Machine._machineForRefinement(
            unfairOutput, carrying: machine.snapshot._swiftTLACarried)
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
        let machine = try completedSearch(configuration)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(machine.state.cycle == [1, 2, 4, 1])
        var later = machine.state
        let four = try #require(later.node.firstIndex(of: 4))
        let three = try #require(later.node.firstIndex(of: 3))
        later.parent[four] = three + 1
        later.parentEdge[four] = 4
        let wrongParent = try FairCycleSearch.Machine._machineForRefinement(
            later, carrying: machine.snapshot._swiftTLACarried)
        #expect(try wrongParent.violatedInvariants(checking: [.expandedEdgesAreAccountedFor], atLevel: 1)
            == [.expandedEdgesAreAccountedFor])

        let direct = FairCycleProblem(edges: [[.init(target: 2, rank: 1, takes: [false]),
                                               .init(target: 1, rank: 1, takes: [true])],
                                              [.init(target: 1, rank: 1, takes: [true])]],
                                      strong: [true], enabled: [[true], [true]], required: [], root: 1).configuration
        let shortest = try completedSearch(direct)
        #expect(try shortest.violatedInvariants(atLevel: 1).isEmpty)
        var longer = shortest.state
        longer.bestParent = 2
        longer.bestEdge = 3
        let wrongLength = try FairCycleSearch.Machine._machineForRefinement(
            longer, carrying: shortest.snapshot._swiftTLACarried)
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
        let machine = try completedSearch(configuration)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        var cursor = machine.state
        cursor.current = 0
        let wrongCursor = try FairCycleSearch.Machine._machineForRefinement(
            cursor, carrying: machine.snapshot._swiftTLACarried)
        #expect(try wrongCursor.violatedInvariants(checking: [.queueCursorsAreValid], atLevel: 1)
            == [.queueCursorsAreValid])
        var incomplete = machine.state
        incomplete.head = 2
        let unfinishedLevel = try FairCycleSearch.Machine._machineForRefinement(
            incomplete, carrying: machine.snapshot._swiftTLACarried)
        #expect(try unfinishedLevel.violatedInvariants(checking: [.foundExpandedTheWinningLevel], atLevel: 1)
            == [.foundExpandedTheWinningLevel])

        let noCycle = FairCycleProblem(edges: [[.init(target: 1, rank: 1, takes: [false])]],
                                       strong: [true], enabled: [[true]], required: [], root: 1).configuration
        let unsuccessful = try completedSearch(noCycle)
        #expect(try unsuccessful.violatedInvariants(atLevel: 1).isEmpty)
        var skipped = unsuccessful.state
        skipped.head = 0
        let earlyExit = try FairCycleSearch.Machine._machineForRefinement(
            skipped, carrying: unsuccessful.snapshot._swiftTLACarried)
        #expect(try earlyExit.violatedInvariants(checking: [.notFoundMeansNoFairCycle], atLevel: 1)
            == [.notFoundMeansNoFairCycle])
    }

    @Test("one search can answer a walk revisiting its root, a failed search and then a different root")
    func reusesSearchAfterSuccessAndFailure() throws {
        let branches = FairCycleProblem(
            edges: [[.init(target: 2, rank: 1, takes: [true, false]), .init(target: 3, rank: 2, takes: [false, true])],
                    [.init(target: 1, rank: 1, takes: [false, false])],
                    [.init(target: 1, rank: 1, takes: [false, false])]],
            strong: [true, true], enabled: [[true, true], [false, false], [false, false]], required: [3], root: 1)
        let blocked = FairCycleProblem(edges: [[.init(target: 1, rank: 1, takes: [false])]],
                                       strong: [false], enabled: [[true]], required: [], root: 1)
        let parallel = FairCycleProblem(edges: [[], [.init(target: 2, rank: 1, takes: []),
                                                      .init(target: 2, rank: 1, takes: [])]],
                                        strong: [], enabled: [[], []], required: [], root: 2)
        var machine = try FairCycleSearch.Machine.makeMachine()
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try askForCycle(branches.configuration, on: &machine)
            == .answer(found: true, cycle: [1, 2, 1, 3, 1], cycleEdges: [1, 3, 2, 4]))
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try askForCycle(blocked.configuration, on: &machine)
            == .answer(found: false, cycle: [], cycleEdges: []))
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try askForCycle(parallel.configuration, on: &machine)
            == .answer(found: true, cycle: [2, 2], cycleEdges: [1]))
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
    }

    @Test("without a fair start the holder can stutter forever without receiving an answer")
    func terminationRequiresFairness() throws {
        typealias Holder = FairCycleSearchSelfCheck.Machine
        let question = FairCycleProblem(edges: [[.init(target: 1, rank: 1, takes: [])]],
                                        strong: [], enabled: [[]], required: [], root: 1)
        let report = try CheckRequest<Holder>("no promise", configuration: question.configuration,
            checking: [.terminates], deadlock: nil, behavior: .initialAndNext).checkReport(maximumStates: 1_000)
        guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); return }
        #expect(reached.temporalResults[.terminates]?.status == .violated)
    }

    @Test("the model keeps its invariants and always ends on small problems")
    func modelHoldsItsClaims() throws {
        var generator = SeededGenerator(state: 0xC1A1_0001)
        for _ in 0..<40 {
            let problem = FairCycleProblem.random(nodes: 3, conditions: 2, using: &generator)
            let report = try CheckRequest<FairCycleSearchSelfCheck.Machine>(
                "fair cycle", configuration: problem.configuration,
                checking: Set(FairCycleSearchSelfCheck.Machine.Property.allCases), deadlock: nil)
                .checkReport(maximumStates: 100_000)
            guard case .exhausted(let reached) = report.outcome else {
                Issue.record("\(problem): \(report.description)")
                continue
            }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied, "\(problem)")
        }
    }
}
