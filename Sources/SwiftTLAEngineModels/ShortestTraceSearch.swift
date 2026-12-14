import SwiftTLA
import SwiftTLAMacros

/// Breadth-first search over a finished graph of numbered states, and the shortest trace to one of them.
///
/// The graph comes from the configuration and never changes. States are numbered from one. The edges
/// that leave state `s` are positions `offsets[s] + 1` through `offsets[s + 1]` of `targets` (compressed
/// rows). The model knows numbers only: the caller keeps the state that each number stands for and the
/// action that each edge position stands for.
///
/// Output: `found`, and when it is true, `trace` and `traceEdges`. `trace` holds the states from an initial
/// state to the goal. `traceEdges[i]` is the position in `targets` of the edge that leads to `trace[i]`, and
/// zero for the initial state `trace[1]`. The two arrays are the pairs `(action, state)` that
/// `ReachabilityGraph.trace(to:)` returns, in the same order.
///
/// `admit` reads the initial states in order and `admitState` gives each new one level one. `take`
/// removes the next state from the frontier, which is the part of `queue` after position `head`, and makes
/// it `current`. `scan` reads the next edge of `current` and names its target `candidate`; `discover`
/// gives a candidate seen for the first time its level, the state it was found from and the edge it was
/// found by. With a goal, the search stops when the goal is visited. `startTrace` then makes room for one
/// trace entry for each level of the goal, and `extendTrace` writes them from the goal back, following
/// the found-from states: a state at level `n` is entry `n`. With goal zero the search visits every
/// reachable state and writes no trace.
///
/// The steps of `ReachabilityGraph.trace(to:)` (ReachabilityGraph.swift) and where each one is here:
///
/// | Statement of `trace(to:)`                                           | Here |
/// |---------------------------------------------------------------------|------|
/// | `guard transitions.index(forKey: target) != nil \|\| ...`           | the caller |
/// | `let root = inGraph ? target : predecessors[target]?.source`, `guard let root` | the caller; `goal` is the number of `root` |
/// | `var queue = initialOrder`                                          | `admit`, `admitState`: `queue.append(candidate)`, in the order of `initial` |
/// | `var visited = Set(queue)`                                          | `admitState`: `level[candidate] = 1`; visited means a level above zero. A state listed twice is appended once: `trace(to:)` appends it twice, and expanding it again visits nothing new, so the trace is the same |
/// | `var paths: [Snapshot: (source, action)] = [:]`                     | `parent`, `parentEdge`, zero for no entry |
/// | `var index = 0`                                                     | `head = 0` |
/// | `while !visited.contains(root), index < queue.count`                | `take`: `head < queue.count && !found`; `admitState` sets `found` when the goal is an initial state |
/// | `let source = queue[index]`, `index += 1`                           | `take`: `head += 1`, `current = queue[head]` |
/// | `for edge in transitions[source] ?? []`, in list order              | `take`: `edge = offsets[current]`; `scan`: `candidate = targets[edge + 1]` while `edge < offsets[current + 1]` |
/// | `where visited.insert(edge.target).inserted`                        | `scan`: `level[candidate] == 0` goes to `discover`; otherwise `edge += 1` and the next edge |
/// | `paths[edge.target] = (source, edge.action)`                        | `discover`: `parent[candidate] = current`, `parentEdge[candidate] = edge + 1`, and `level` one more than `current`'s |
/// | `if edge.target == root { break }`                                  | `discover`: `found = candidate == goal`; `scan` then goes to `take`, whose condition is false |
/// | `queue.append(edge.target)`                                         | `discover`: `queue.append(candidate)`. The goal is appended too; no step takes it, because the search ends |
/// | `guard visited.contains(root) else { throw ... }`                   | the caller, on `found == false` |
/// | `var current = root`, `while let previous = paths[current]`         | `startTrace`: `walker = goal`; `walk`: `walker != 0` |
/// | `path.append((previous.action, current))`, `current = previous.source` | `extendTrace`: `trace[level[walker]] = walker`, `traceEdges[level[walker]] = parentEdge[walker]`, `walker = parent[walker]` |
/// | `path.append((nil, current))`                                       | `extendTrace` on the initial state, whose `parentEdge` is zero |
/// | `path.reverse()`                                                    | none: entries are written at their level, so `trace` is already in initial-first order |
/// | `if !inGraph, let boundary = predecessors[target] { path.append(...) }` | the caller |
///
/// So the model chooses the same trace as `trace(to:)`: initial states in order, sources in queue order,
/// edges in list order, and the first way found to each state.
///
/// Each step that writes an array element is a `Do` step with no condition, so the generated machine
/// writes the array's own buffer.
@TLAModel
package enum ShortestTraceSearch {
    package struct Configuration: Sendable {
        package let stateCount: Int
        /// One entry for each state and one more: the number of edges that leave earlier states.
        package let offsets: [Int]
        package let targets: [Int]
        package let initial: [Int]
        /// The state to find a trace to, or zero to visit every reachable state.
        package let goal: Int
    }

    package struct State {
        /// One for an initial state, one more than the level of the state it was found from for any
        /// other visited state, zero for a state not visited.
        package var level: [Int]
        /// The state each state was found from. Zero for an initial state and for a state not visited.
        package var parent: [Int]
        /// The position in `targets` of the edge each state was found by. Zero where `parent` is zero.
        package var parentEdge: [Int]
        /// Visited states in the order of discovery.
        package var queue: [Int] = []
        /// Initial states read so far. The one read last is `initial[admitted]`.
        package var admitted: Int = 0
        /// States taken from the queue so far. The one taken last is `queue[head]`.
        package var head: Int = 0
        /// The state taken last, `queue[head]`: its edges are being read. Zero before the first is taken.
        package var current: Int = 0
        /// The position in `targets` of the last edge of `current` that has been dealt with.
        package var edge: Int = 0
        /// The state being considered for a visit: the initial state read last, or the target of the edge
        /// after `edge`.
        package var candidate: Int = 0
        /// The goal has a level.
        package var found: Bool = false
        /// The next state to write into the trace, zero when there is none.
        package var walker: Int = 0
        /// The trace from an initial state to the goal. Empty until the goal is found; then one entry for each
        /// level of the goal, zero until written.
        package var trace: [Int] = []
        /// For each entry of `trace`, the position in `targets` of the edge that leads to it. Zero for the
        /// initial state and for an entry not yet written.
        package var traceEdges: [Int] = []
    }

    package enum Action: String, CaseIterable, Sendable {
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
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ShortestTraceSearch") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                level: .value(SequenceMapping(length: config.stateCount) { _ in 0 }),
                parent: .value(SequenceMapping(length: config.stateCount) { _ in 0 }),
                parentEdge: .value(SequenceMapping(length: config.stateCount) { _ in 0 }))

            // The offsets describe one run of edges for each state, in state order, and every number
            // in the graph is a state.
            // Keep each overloaded expression small for the minimum Swift compiler.
            let hasOffsetShape: Expr<Bool> = config.stateCount >= 0 && config.offsets.count == config.stateCount + 1
            let hasEndpointOffsets: Expr<Bool> = hasOffsetShape
                && config.offsets[1] == 0 && config.offsets[config.stateCount + 1] == config.targets.count
            let hasOrderedOffsets: Expr<Bool> = hasEndpointOffsets && IntRange(1, through: config.stateCount).allSatisfy { number in
                config.offsets[number] <= config.offsets[number + 1]
            }
            let hasValidTargets: Expr<Bool> = hasOrderedOffsets && IntRange(1, through: config.targets.count).allSatisfy { position in
                config.targets[position] >= 1 && config.targets[position] <= config.stateCount
            }
            let hasValidStarts: Expr<Bool> = hasValidTargets && IntRange(1, through: config.initial.count).allSatisfy { position in
                config.initial[position] >= 1 && config.initial[position] <= config.stateCount
            }
            Assume(hasValidStarts && config.goal >= 0 && config.goal <= config.stateCount)

            Algorithm("ShortestTraceSearch", fairness: .weak) {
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
                    state.level[state.candidate].set(state.level[state.current] + 1)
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
                    let hasCurrentCursor: Expr<Bool> = (state.head == 0 && state.current == 0)
                        || (state.head > 0 && state.current == state.queue[state.head]
                            && state.edge >= config.offsets[state.current]
                            && state.edge <= config.offsets[state.current + 1])
                    state.admitted >= 0
                    state.admitted <= config.initial.count
                    state.head >= 0
                    state.head <= state.queue.count
                    state.level.count == config.stateCount
                    state.parent.count == config.stateCount
                    state.parentEdge.count == config.stateCount
                    state.candidate >= 0
                    state.candidate <= config.stateCount
                    state.walker >= 0
                    state.walker <= config.stateCount
                    hasCurrentCursor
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
                        let level: Expr<Int> = state.level[number]
                        let parent: Expr<Int> = state.parent[number]
                        let edge: Expr<Int> = state.parentEdge[number]
                        let unseen: Expr<Bool> = level == 0 && parent == 0 && edge == 0
                        let root: Expr<Bool> = level == 1 && parent == 0 && edge == 0 && config.initial.contains(number)
                        let foundFromParent: Expr<Bool> = level > 1 && parent != 0 && level == state.level[parent] + 1
                        let edgeLeavesParent: Expr<Bool> = foundFromParent
                            && edge > config.offsets[parent] && edge <= config.offsets[parent + 1]
                        return unseen || root || (edgeLeavesParent && config.targets[edge] == number)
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
                    state.trace.count == 0 || (state.found && state.trace.count == state.level[config.goal])
                    IntRange(1, through: state.trace.count).allSatisfy { position in
                        let traced: Expr<Int> = state.trace[position]
                        let edge: Expr<Int> = state.traceEdges[position]
                        let unwritten: Expr<Bool> = traced == 0 && edge == 0
                        let reached: Expr<Bool> = traced > 0 && state.level[traced] == position
                            && edge == state.parentEdge[traced]
                        return unwritten || (reached && (position < state.trace.count || traced == config.goal)
                            && (position == state.trace.count || state.parent[state.trace[position + 1]] == traced))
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

extension ShortestTraceSearch.Configuration {
    /// A step limit no run reaches. Reading the initial states takes at most two steps for each and one
    /// to leave the loop. Each state is taken once, discovered once and put in the trace once, and each of
    /// those returns to a step that selects the next one. Each edge is read once.
    package var stepBound: Int { 2 * initial.count + targets.count + 6 * stateCount + 8 }
}
