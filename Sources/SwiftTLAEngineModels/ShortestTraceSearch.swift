import SwiftTLA
import SwiftTLAMacros

/// Breadth-first search over a finished graph of numbered states, and the shortest trace to one of them.
///
/// The graph comes from the configuration and never changes. States are numbered from one. The edges
/// that leave state `s` are positions `offsets[s] + 1` through `offsets[s + 1]` of `targets`. The model
/// knows numbers only: the caller keeps the state and the action that each number and each edge
/// position stands for.
///
/// `admit` gives each initial state level one. `take` removes the next state from the frontier, which is
/// the part of `queue` after position `head`. `scan` looks at the next edge of that state, and `discover`
/// gives a state seen for the first time its level, the state it was found from and the edge it was found by.
/// With a goal, the search stops when the goal is discovered. `startTrace` then puts the goal in the
/// trace, and `extendTrace` follows the found-from states back to an initial state. With goal zero the search visits every
/// reachable state.
///
/// Each step that writes an array is a `Do` step with no condition, so the generated machine writes the
/// array's own buffer.
@TLAModel
enum ShortestTraceSearch {
    struct Configuration: Sendable {
        let stateCount: Int
        /// One entry for each state and one more: the number of edges that leave earlier states.
        let offsets: [Int]
        let targets: [Int]
        let initial: [Int]
        /// The state to find a trace to, or zero to visit every reachable state.
        let goal: Int
    }

    struct State {
        /// One for an initial state, one more than the level of the state it was found from for any
        /// other visited state, zero for a state not visited.
        var level: [Int]
        /// The state each state was found from. Zero for an initial state and for a state not visited.
        var parent: [Int]
        /// The position in `targets` of the edge each state was found by. Zero where `parent` is zero.
        var parentEdge: [Int]
        /// Visited states in the order of discovery.
        var queue: [Int] = []
        /// Initial states read so far. The one read last is `initial[admitted]`.
        var admitted: Int = 0
        /// States taken from the queue so far. The one taken last is `queue[head]`: its edges are being read.
        var head: Int = 0
        /// The position in `targets` of the edge read last. `scan` reads the edge after it.
        var edge: Int = 0
        /// The goal has a level.
        var found: Bool = false
        /// The trace from the goal back to an initial state.
        var trace: [Int] = []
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
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ShortestTraceSearch") { (initialScope: SpecificationScope, config: Configuration.Fields) in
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

            Algorithm("ShortestTraceSearch", fairness: .weak) {
                While(Action.admit, state.admitted < config.initial.count) {
                    state.admitted += 1
                    // An initial state listed twice is admitted once.
                    If(state.level[config.initial[state.admitted]] == 0) {
                        Goto(Action.admitState)
                    }
                }
                While(Action.take, state.head < state.queue.count && !state.found) {
                    state.head += 1
                    state.edge.set(config.offsets[state.queue[state.head]])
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
                    state.level[config.initial[state.admitted]].set(1)
                    state.queue.append(config.initial[state.admitted])
                    state.found.set(state.found || config.initial[state.admitted] == config.goal)
                    Goto(Action.admit)
                }
                Do(Action.scan) {
                    If(state.found) {
                        Goto(Action.take)
                    }.ElseIf(state.edge == config.offsets[state.queue[state.head] + 1]) {
                        Goto(Action.take)
                    }.ElseIf(state.level[config.targets[state.edge + 1]] == 0) {
                        Goto(Action.discover)
                    } else: {
                        state.edge += 1
                        Goto(Action.scan)
                    }
                }
                Do(Action.discover) {
                    state.level[config.targets[state.edge + 1]].set(state.level[state.queue[state.head]] + 1)
                    state.parent[config.targets[state.edge + 1]].set(state.queue[state.head])
                    state.parentEdge[config.targets[state.edge + 1]].set(state.edge + 1)
                    state.queue.append(config.targets[state.edge + 1])
                    state.found.set(config.targets[state.edge + 1] == config.goal)
                    state.edge += 1
                    Goto(Action.scan)
                }
                Do(Action.startTrace) {
                    state.trace.append(config.goal)
                    Goto(Action.walk)
                }
                Do(Action.walk) {
                    If(state.parent[state.trace[state.trace.count]] == 0) {
                        Goto(Action.finish)
                    } else: {
                        Goto(Action.extendTrace)
                    }
                }
                Do(Action.extendTrace) {
                    state.trace.append(state.parent[state.trace[state.trace.count]])
                    Goto(Action.walk)
                }

                Invariant("cursorsStayInRange") {
                    state.admitted >= 0 && state.admitted <= config.initial.count
                        && state.head >= 0 && state.head <= state.queue.count
                        && state.level.count == config.stateCount && state.parent.count == config.stateCount
                        && state.parentEdge.count == config.stateCount
                        && (state.head == 0
                            || (state.edge >= config.offsets[state.queue[state.head]]
                                && state.edge <= config.offsets[state.queue[state.head] + 1]))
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
                        || state.level[state.queue[state.queue.count]] <= state.level[state.queue[state.head]] + 1)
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
                // The same for the edges of the current state that have been read.
                Invariant("readEdgesOfTheCurrentStateLeadToVisitedStates") {
                    state.head == 0
                        || IntRange(config.offsets[state.queue[state.head]] + 1, through: state.edge).allSatisfy { edge in
                            state.level[config.targets[edge]] > 0
                                && state.level[config.targets[edge]] <= state.level[state.queue[state.head]] + 1
                        }
                }
                Invariant("foundMeansTheGoalIsVisited") {
                    state.found == (config.goal != 0 && state.level[config.goal] > 0)
                }
                // A search that ends without its goal has visited every initial state, taken every visited
                // state from the queue and read every edge of the last one. With the two invariants before,
                // every edge of a visited state leads to a visited state: the visited states are the
                // reachable states.
                Invariant("finishedSearchWithoutTheGoalAdmittedEveryInitialState") {
                    !Finished() || state.found
                        || IntRange(1, through: config.initial.count).allSatisfy { position in
                            state.level[config.initial[position]] == 1
                        }
                }
                Invariant("finishedSearchWithoutTheGoalReadEveryEdgeOfEveryVisitedState") {
                    !Finished() || state.found
                        || (state.head == state.queue.count
                            && (state.head == 0 || state.edge == config.offsets[state.queue[state.head] + 1]))
                }
                // The trace starts at the goal and each state in it was found from the next one.
                Invariant("traceFollowsTheStatesFoundFrom") {
                    (state.trace.count == 0 || (state.found && state.trace[1] == config.goal))
                        && IntRange(1, through: state.trace.count - 1).allSatisfy { position in
                            state.trace[position + 1] == state.parent[state.trace[position]]
                        }
                }
                // A finished trace has one state for each level down from the goal's, and ends at an initial state.
                Invariant("finishedTraceReachesAnInitialState") {
                    !Finished() || (
                        (!state.found && state.trace.count == 0)
                            || (state.found && state.trace.count == state.level[config.goal]
                                && state.level[state.trace[state.trace.count]] == 1)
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
    var stepBound: Int { 2 * initial.count + targets.count + 6 * stateCount + 8 }
}
