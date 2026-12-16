import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLAEngineModels

/// A directed graph as plain Swift keeps it: states are numbered from zero, and `successors[state]`
/// lists the targets of its edges in order. An edge may repeat and may lead to its own source.
struct SearchGraph: Sendable, CustomStringConvertible {
    var successors: [[Int]]
    var initial: [Int]

    var description: String { "successors \(successors), initial \(initial)" }

    /// The model's configuration for this graph: states numbered from one, edges in one array.
    func configuration(goal: Int?) -> SwiftTLAEngineModels.ShortestTraceSearch.Configuration {
        var offsets = [0]
        for targets in successors { offsets.append(offsets[offsets.count - 1] + targets.count) }
        return .init(stateCount: successors.count, offsets: offsets,
                     targets: successors.flatMap { $0.map { $0 + 1 } },
                     initial: initial.map { $0 + 1 }, goal: goal.map { $0 + 1 } ?? 0)
    }

    /// The graph on `count` states with an edge from `source` to `target` where bit `source * count + target`
    /// of `edges` is set, and the initial states whose bits of `initial` are set.
    init(count: Int, edges: Int, initial: Int) {
        successors = (0..<count).map { source in
            (0..<count).filter { target in edges & (1 << (source * count + target)) != 0 }
        }
        self.initial = (0..<count).filter { initial & (1 << $0) != 0 }
    }

    init(successors: [[Int]], initial: [Int]) {
        self.successors = successors
        self.initial = initial
    }

    /// Every graph on `count` states with no repeated edge, with every set of initial states.
    static func all(count: Int) -> [SearchGraph] {
        (0..<(1 << (count * count))).flatMap { edges in
            (0..<(1 << count)).map { initial in SearchGraph(count: count, edges: edges, initial: initial) }
        }
    }

    /// Minimum distances by repeated edge relaxation. Nil marks an unreachable state.
    func fewestEdges() -> [Int?] {
        var distance = [Int?](repeating: nil, count: successors.count)
        for state in initial { distance[state] = 0 }
        for _ in successors.indices {
            for (source, targets) in successors.enumerated() {
                guard let here = distance[source] else { continue }
                for target in targets where distance[target].map({ $0 > here + 1 }) ?? true {
                    distance[target] = here + 1
                }
            }
        }
        return distance
    }
}

/// `ShortestTraceSearch` with one defect: a discovered state gets the level of the state it was found
/// from, not one more. It differs from the model in the first line of `discover` only.
@TLAModel(.fixture)
enum LevelKeepingTraceSearch {
    @_FixtureConfiguration struct Configuration: Sendable {
        let stateCount: Int
        let offsets: [Int]
        let targets: [Int]
        let initial: [Int]
        let goal: Int
    }

    @_FixtureState struct State {
        var level: [Int]
        var parent: [Int]
        var parentEdge: [Int]
        var queue: [Int] = []
        var admitted: Int = 0
        var head: Int = 0
        var current: Int = 0
        var edge: Int = 0
        var candidate: Int = 0
        var found: Bool = false
        var walker: Int = 0
        var trace: [Int] = []
        var traceEdges: [Int] = []
    }

    enum Action: String, CaseIterable, Sendable {
        case admit
        case take
        case endSearch
        case finish
        case admitState
        case scan
        case discover
        case startTrace
        case walk
        case extendTrace
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "LevelKeepingTraceSearch") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                level: .value(SequenceMapping(length: config.stateCount) { _ in 0 }),
                parent: .value(SequenceMapping(length: config.stateCount) { _ in 0 }),
                parentEdge: .value(SequenceMapping(length: config.stateCount) { _ in 0 }))

            // The offsets describe one run of edges for each state, in state order, and every number
            // in the graph is a state.
            Assume(
                config.stateCount >= 0 && config.offsets.count == config.stateCount + 1
                    && config.offsets[1] == 0 && config.offsets[config.stateCount + 1] == config.targets.count
                    && IntRange(1, through: config.stateCount).allSatisfy { number in
                        config.offsets[number] <= config.offsets[number + 1]
                    }
                    && IntRange(1, through: config.targets.count).allSatisfy { position in
                        config.targets[position] >= 1 && config.targets[position] <= config.stateCount
                    }
                    && IntRange(1, through: config.initial.count).allSatisfy { position in
                        config.initial[position] >= 1 && config.initial[position] <= config.stateCount
                    }
                    && config.goal >= 0 && config.goal <= config.stateCount
            )

            Algorithm("LevelKeepingTraceSearch", fairness: .weak) {
                While(Action.admit, state.admitted < config.initial.count) {
                    state.admitted += 1
                    state.candidate.set(config.initial[state.admitted])
                    // An initial state listed twice is admitted once.
                    If(state.level[state.candidate] == 0) {
                        Goto(Action.admitState)
                    }
                }
                While(Action.take, state.head < state.queue.count && !state.found) {
                    state.head += 1
                    state.current.set(state.queue[state.head])
                    state.edge.set(config.offsets[state.current])
                    Goto(Action.scan)
                }
                Do(Action.endSearch) {
                    If(state.found) {
                        Goto(Action.startTrace)
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.admitState) {
                    state.level[state.candidate].set(1)
                    state.queue.append(state.candidate)
                    state.found.set(state.found || state.candidate == config.goal)
                    Goto(Action.admit)
                }
                Do(Action.scan) {
                    If(state.found || state.edge == config.offsets[state.current + 1]) {
                        Goto(Action.take)
                    } else: {
                        state.candidate.set(config.targets[state.edge + 1])
                        If(state.level[state.candidate] == 0) {
                            Goto(Action.discover)
                        } else: {
                            state.edge += 1
                            Goto(Action.scan)
                        }
                    }
                }
                Do(Action.discover) {
                    state.level[state.candidate].set(state.level[state.current])
                    state.parent[state.candidate].set(state.current)
                    state.parentEdge[state.candidate].set(state.edge + 1)
                    state.queue.append(state.candidate)
                    state.found.set(state.candidate == config.goal)
                    state.edge += 1
                    Goto(Action.scan)
                }
                Do(Action.startTrace) {
                    state.trace.set(SequenceMapping(length: state.level[config.goal]) { _ in 0 })
                    state.traceEdges.set(SequenceMapping(length: state.level[config.goal]) { _ in 0 })
                    state.walker.set(config.goal)
                    Goto(Action.walk)
                }
                Do(Action.walk) {
                    If(state.walker == 0) {
                        Goto(Action.finish)
                    } else: {
                        Goto(Action.extendTrace)
                    }
                }
                Do(Action.extendTrace) {
                    state.trace[state.level[state.walker]].set(state.walker)
                    state.traceEdges[state.level[state.walker]].set(state.parentEdge[state.walker])
                    state.walker.set(state.parent[state.walker])
                    Goto(Action.walk)
                }

                Invariant("cursorsStayInRange") {
                    state.admitted >= 0 && state.admitted <= config.initial.count
                        && state.head >= 0 && state.head <= state.queue.count
                        && state.level.count == config.stateCount && state.parent.count == config.stateCount
                        && state.parentEdge.count == config.stateCount
                        && state.candidate >= 0 && state.candidate <= config.stateCount
                        && state.walker >= 0 && state.walker <= config.stateCount
                        && ((state.head == 0 && state.current == 0)
                            || (state.head > 0 && state.current == state.queue[state.head]
                                && state.edge >= config.offsets[state.current]
                                && state.edge <= config.offsets[state.current + 1]))
                }
                // The queue holds exactly the visited states, each one once.
                Invariant("queueHoldsEachVisitedStateOnce") {
                    IntRange(1, through: state.queue.count).allSatisfy { position in
                        state.level[state.queue[position]] > 0
                            && state.queue.filter { number in number == state.queue[position] }.count == 1
                    }
                    && IntRange(1, through: config.stateCount).allSatisfy { number in
                        state.level[number] == 0 || state.queue.contains(number)
                    }
                }
                // Breadth-first order: levels never fall along the queue, and the frontier spans at most
                // the level of the state being expanded and the next one.
                Invariant("queueIsInLevelOrder") {
                    IntRange(1, through: state.queue.count - 1).allSatisfy { position in
                        state.level[state.queue[position]] <= state.level[state.queue[position + 1]]
                    }
                    && (state.head == 0
                        || state.level[state.queue[state.queue.count]] <= state.level[state.current] + 1)
                }
                // A visited state is an initial state at level one with nothing before it, or it is one
                // level after the state it was found from, by an edge of the graph that joins the two.
                Invariant("levelIsOneMoreThanTheLevelOfTheStateFoundFrom") {
                    IntRange(1, through: config.stateCount).allSatisfy { number in
                        (state.level[number] == 0 && state.parent[number] == 0 && state.parentEdge[number] == 0)
                            || (state.level[number] == 1 && state.parent[number] == 0 && state.parentEdge[number] == 0
                                && config.initial.contains(number))
                            || (state.level[number] > 1 && state.parent[number] != 0
                                && state.level[number] == state.level[state.parent[number]] + 1
                                && state.parentEdge[number] > config.offsets[state.parent[number]]
                                && state.parentEdge[number] <= config.offsets[state.parent[number] + 1]
                                && config.targets[state.parentEdge[number]] == number)
                    }
                }
                // Every edge of a state taken from the queue before the current one leads to a visited
                // state no more than one level later. No shorter way to a state is left unread.
                Invariant("expandedStatesHaveEverySuccessorVisited") {
                    IntRange(1, through: state.head - 1).allSatisfy { position in
                        IntRange(config.offsets[state.queue[position]] + 1,
                                 through: config.offsets[state.queue[position] + 1]).allSatisfy { edge in
                            state.level[config.targets[edge]] > 0
                                && state.level[config.targets[edge]] <= state.level[state.queue[position]] + 1
                        }
                    }
                }
                // The same for the edges of the current state that have been dealt with.
                Invariant("readEdgesOfTheCurrentStateLeadToVisitedStates") {
                    state.head == 0
                        || IntRange(config.offsets[state.current] + 1, through: state.edge).allSatisfy { edge in
                            state.level[config.targets[edge]] > 0
                                && state.level[config.targets[edge]] <= state.level[state.current] + 1
                        }
                }
                Invariant("foundMeansTheGoalIsVisited") {
                    state.found == (config.goal != 0 && state.level[config.goal] > 0)
                }
                // A search that ends without its goal has visited every initial state, taken every visited
                // state from the queue and dealt with every edge of the last one, and every edge of a visited
                // state leads to a visited state. With the found-from states above, the visited states are
                // exactly the reachable states.
                Invariant("finishedSearchWithoutTheGoalVisitedEveryReachableState") {
                    !Finished() || state.found || (
                        IntRange(1, through: config.initial.count).allSatisfy { position in
                            state.level[config.initial[position]] == 1
                        }
                        && state.head == state.queue.count
                        && (state.head == 0 || state.edge == config.offsets[state.current + 1])
                        && IntRange(1, through: config.stateCount).allSatisfy { number in
                            state.level[number] == 0
                                || IntRange(config.offsets[number] + 1, through: config.offsets[number + 1])
                                    .allSatisfy { edge in state.level[config.targets[edge]] > 0 }
                        }
                    )
                }
                // Each written trace entry is a state at the entry's level, with the edge it was found by,
                // and the state it was found from is the entry before it. The last entry is the goal.
                Invariant("traceFollowsTheStatesFoundFrom") {
                    state.traceEdges.count == state.trace.count
                        && (state.trace.count == 0 || (state.found && state.trace.count == state.level[config.goal]))
                        && IntRange(1, through: state.trace.count).allSatisfy { position in
                            (state.trace[position] == 0 && state.traceEdges[position] == 0)
                                || (state.trace[position] > 0 && state.level[state.trace[position]] == position
                                    && state.traceEdges[position] == state.parentEdge[state.trace[position]]
                                    && (position < state.trace.count || state.trace[position] == config.goal)
                                    && (position == state.trace.count
                                        || state.parent[state.trace[position + 1]] == state.trace[position]))
                        }
                }
                // The trace is written from the goal back: the entries after the walker's level are written,
                // the others are not, and the walker is the state the last written entry was found from.
                Invariant("traceIsWrittenFromTheGoalBack") {
                    state.walker == 0
                        || (state.level[state.walker] > 0 && state.level[state.walker] <= state.trace.count
                            && IntRange(1, through: state.trace.count).allSatisfy { position in
                                (state.trace[position] == 0) == (position <= state.level[state.walker])
                            }
                            && (state.level[state.walker] == state.trace.count
                                || state.parent[state.trace[state.level[state.walker] + 1]] == state.walker))
                }
                // A finished trace has every entry written, one for each level of the goal, and starts at an
                // initial state reached by no edge.
                Invariant("finishedTraceReachesAnInitialState") {
                    !Finished() || (
                        (!state.found && state.trace.count == 0)
                            || (state.found && state.walker == 0 && state.trace.count == state.level[config.goal]
                                && IntRange(1, through: state.trace.count).allSatisfy { position in state.trace[position] > 0 }
                                && state.level[state.trace[1]] == 1 && state.traceEdges[1] == 0)
                    )
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

/// A walk along a numbered graph given as compressed rows, as `ShortestTraceSearch` reads it: from state
/// `node`, action `followEdge1` follows edge `offsets[node] + 1`, `followEdge2` the edge after it, and so on, up to
/// four edges for each state. Explored by `ReachabilityGraph`, it gives a graph whose shortest traces
/// `ReachabilityGraph.trace(to:)` computes.
@TLAModel(.fixture)
enum EdgeListWalk {
    @_FixtureConfiguration struct Configuration: Sendable {
        let stateCount: Int
        let offsets: [Int]
        let targets: [Int]
    }

    @_FixtureState struct State {
        var node: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case followEdge1, followEdge2, followEdge3, followEdge4
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "EdgeListWalk") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, node: .oneOf(IntRange(1, through: config.stateCount)))
            Do(Action.followEdge1, when: config.offsets[state.node + 1] - config.offsets[state.node] >= 1) {
                state.node.set(config.targets[config.offsets[state.node] + 1])
            }
            Do(Action.followEdge2, when: config.offsets[state.node + 1] - config.offsets[state.node] >= 2) {
                state.node.set(config.targets[config.offsets[state.node] + 2])
            }
            Do(Action.followEdge3, when: config.offsets[state.node + 1] - config.offsets[state.node] >= 3) {
                state.node.set(config.targets[config.offsets[state.node] + 3])
            }
            Do(Action.followEdge4, when: config.offsets[state.node + 1] - config.offsets[state.node] >= 4) {
                state.node.set(config.targets[config.offsets[state.node] + 4])
            }
        }
    }
}
