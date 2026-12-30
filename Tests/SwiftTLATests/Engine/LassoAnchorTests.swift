@_spi(Checking) @testable import SwiftTLA
import Testing

struct LassoAnchorTests {
    /// States 1 and 2 form a fair pair. The exit to 3 offers a shorter cycle.
    /// Two equal-ranked occurrences go from 2 to 1. The first must survive.
    private func search(starts: [Int], via: [Bool] = []) throws -> LassoSearch {
        let graph = StateGraph(count: 4, offsets: [0, 1, 4, 5, 6], targets: [2, 1, 1, 3, 3, 2], initial: starts)
        let enabled = [true, true, true, true]
        let allMoves = Array(repeating: true, count: graph.targets.count)
        let fairness = Fairness(strong: [false], takes: allMoves, enabled: enabled)
        let input = TemporalGraph(graph: graph, fairness: fairness, stateRanks: [1, 2, 3, 4],
                                  actionRanks: [7, 1, 2, 2, 3, 4, 5])
        let region = LassoRegion(first: enabled, via: via, second: enabled, visit: [], allowed: allMoves, stutter: enabled)
        var machine = try _CheckedSubject<LassoSearch>(configuredWith: .init())
        var replies: [LassoSearch.Output] = []
        let question = _CheckedSubject<LassoSearch>.Action.find(input: input, groups: [[3], [1, 2]], region: region)
        // Supply the same bound graph and region that TemporalJudge passes to its child.
        try MachineRun.run(&machine, input: question, guarded: false, admitted: true) { outputs, _ in
            replies.append(contentsOf: outputs)
        }
        let state = try machine._systemModelForStep()
        #expect(replies == [.answer(trace: state.best)])
        return state
    }

    @Test func fairStartKeepsTheWholeGroupAndOnlyOneRoot() throws {
        let answer = try search(starts: [2])
        #expect(answer.groups == [[1, 2]])
        #expect(answer.roots == [2])
        #expect(answer.best == Trace(path: [2], loop: [1, 2], edges: [2, 1]))
    }

    @Test func transientStartStillFindsItsFairContinuation() throws {
        let answer = try search(starts: [4])
        #expect(answer.best == Trace(path: [4, 2], loop: [1, 2], edges: [6, 2, 1]))
    }

    @Test func triggerCanRequireLeavingTheInitialFairGroup() throws {
        let answer = try search(starts: [2], via: [false, false, true, false])
        #expect(answer.best == Trace(path: [2, 3], loop: [3], edges: [4, 5]))
    }

    @Test func equallyShortPrefixesStillCompareLoopLengths() throws {
        let answer = try search(starts: [2, 3])
        #expect(answer.best == Trace(path: [3], loop: [3], edges: [5]))
    }
}
