import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLAMacros

/// The first slice of the engine checking itself: the liveness search and the shortest-trace search, composed,
/// on every graph of three states and every choice of goal states, against a brute-force answer.
///
/// Out loud: pick a graph and the states that count as reaching the goal. The question is whether some fair
/// behavior from state 1 never reaches the goal. Keep only the edges between states that are not goals. The
/// trace search walks that graph from state 1 and records how far each state is. The fair-group search splits
/// it into groups and keeps the ones a fair behavior can stay in forever. The goal can be missed when a fair
/// group holds a state the walk reached. The claims compare both answers with a separate answer that tries
/// every path.
///
/// Fairness is one weak promise: the behavior moves whenever its state has an edge, goal or not. So a fair
/// behavior can stop for good only at a state with no edge at all.
@TLAModel
struct LivenessSelfCheck {
    /// Bit `(s - 1) * 3 + (t - 1)` is set when there is an edge from state `s` to state `t`.
    let edges: Int
    /// Bit `s - 1` is set when state `s` is a goal.
    let goal: Int
    /// The graph both searches see, numbered as they want it: only the edges between states that are not goals.
    let offsets: [Int]
    let targets: [Int]
    /// `[1]`, or nothing when state 1 is itself a goal.
    let initial: [Int]
    /// Every edge takes the one promise.
    let takes: [Bool]
    /// The behavior can move from each state: it has an edge, to a goal or not.
    let moves: [Bool]
    @Owned private(set) var reach: SwiftTLAEngineModels.ShortestTraceSearch
    @Owned private(set) var groups: SwiftTLAEngineModels.FairLoopSearch
    private(set) var answered = false
    private(set) var fair: [[Bool]] = []

    init(edges: Int, goal: Int, offsets: [Int], targets: [Int], initial: [Int], takes: [Bool], moves: [Bool]) {
        self.edges = edges
        self.goal = goal
        self.offsets = offsets
        self.targets = targets
        self.initial = initial
        self.takes = takes
        self.moves = moves
        reach = SwiftTLAEngineModels.ShortestTraceSearch(stateCount: 3, offsets: offsets, targets: targets, initial: initial, goal: 0)
        groups = SwiftTLAEngineModels.FairLoopSearch()
    }

    /// Ask the fair-group search, then keep calling it until it answers.
    @Fair @Action mutating func search() throws {
        try #when(!answered)
        if !groups.searching {
            let all = SwiftTLAEngineModels.StateSet(members: [true, true, true])
            groups.search(graph: SwiftTLAEngineModels.StateGraph(count: 3, offsets: offsets, targets: targets, initial: initial),
                          fairness: SwiftTLAEngineModels.Fairness(strong: [false], takes: takes, enabled: moves),
                          within: all, meeting: all)
        } else {
            try groups.judgeNext()
        }
    }

    @Outputs(of: \Self.groups)
    private mutating func groupsSaid(_ output: SwiftTLAEngineModels.FairLoopSearch.Output) {
        switch output {
        case .found(let found):
            fair = found.map { $0.members }
            answered = true
        }
    }

    // MARK: The brute-force answer, which reads only `edges` and `goal` and tries every path

    func bit(_ mask: Int, _ index: Int) -> Bool {
        (mask / [1, 2, 4, 8, 16, 32, 64, 128, 256][index]) % 2 == 1
    }

    func isGoal(_ state: Int) -> Bool { bit(goal, state - 1) }

    func hasEdge(_ source: Int, _ target: Int) -> Bool { bit(edges, (source - 1) * 3 + target - 1) }

    func movesFrom(_ state: Int) -> Bool { [1, 2, 3].contains { target in hasEdge(state, target) } }

    /// An edge between two states that are not goals.
    func kept(_ source: Int, _ target: Int) -> Bool { hasEdge(source, target) && !isGoal(source) && !isGoal(target) }

    /// A path of exactly `steps` such edges, at most three, leads from `source` to `target`. Written out for each
    /// length, so it shares nothing with either search.
    func walks(_ source: Int, _ target: Int, _ steps: Int) -> Bool {
        let none = source == target && !isGoal(source)
        let one = kept(source, target)
        let two = [1, 2, 3].contains { middle in kept(source, middle) && kept(middle, target) }
        let three = [1, 2, 3].contains { first in
            [1, 2, 3].contains { second in kept(source, first) && kept(first, second) && kept(second, target) }
        }
        return steps == 0 ? none : steps == 1 ? one : steps == 2 ? two : three
    }

    /// One more than the fewest such edges from state 1 to `state`, or 0 when no path leads there.
    func distance(_ state: Int) -> Int {
        walks(1, state, 0) ? 1 : walks(1, state, 1) ? 2 : walks(1, state, 2) ? 3 : 0
    }

    /// Some fair behavior from state 1 never reaches a goal: it gets, past no goal, to a state with no edge at
    /// all, or to a state on a loop of states that are not goals.
    var goalCanBeMissed: Bool {
        [1, 2, 3].contains { state in
            distance(state) > 0 && (!movesFrom(state) || [1, 2, 3].contains { steps in walks(state, state, steps) })
        }
    }

    /// The graph the searches were given is the one `edges` and `goal` describe.
    @Assumption var searchesSeeThisGraph: Bool {
        offsets.count == 4 && offsets[0] == 0 && offsets[3] == targets.count
            && [1, 2, 3].allSatisfy { source in
                offsets[source - 1] <= offsets[source]
                    && (offsets[source - 1]..<offsets[source]).map { edge in targets[edge] }
                        == [1, 2, 3].filter { target in kept(source, target) }
                    && moves[source - 1] == movesFrom(source)
            }
            && initial == (isGoal(1) ? [] : [1]) && takes.count == targets.count && takes.allSatisfy { each in each }
    }

    // MARK: Claims

    /// The walk has read every edge it will read.
    var walked: Bool {
        reach.admitted == initial.count && reach.head == reach.queue.count
            && (reach.current == 0 || reach.edge == offsets[reach.current])
    }

    /// A fair group holds a state the walk reached from state 1.
    var missesGoal: Bool {
        fair.contains { group in (1...3).contains { state in group[state - 1] && reach.level[state - 1] > 0 } }
    }

    /// Once both searches are done, they say the goal can be missed exactly when the brute-force answer does.
    @Invariant var agreesWithEveryPath: Bool {
        !answered || !walked || missesGoal == goalCanBeMissed
    }

    /// Once the walk is done, each state's level is one more than its fewest steps from state 1, and each state
    /// was found from a state one level up, along a real edge. So every trace read back from it is a shortest one.
    @Invariant var tracesAreShortest: Bool {
        !walked || [1, 2, 3].allSatisfy { state in
            reach.level[state - 1] == distance(state)
                && (reach.level[state - 1] <= 1 || (reach.parent[state - 1] > 0
                    && kept(reach.parent[state - 1], state)
                    && reach.level[reach.parent[state - 1] - 1] == reach.level[state - 1] - 1))
        }
    }

    /// The search always answers, and the walk always reaches every state it can: the claims above
    /// hold only once it has, so a walk that stopped early would make them pass without comparing.
    @Temporal var answers: TemporalProperty { .eventually(answered && walked) }
}

