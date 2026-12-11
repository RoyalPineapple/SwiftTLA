import SwiftTLA
import SwiftTLAMacros

/// Sums the configured input one element at a step, then appends the total to a log.
@TLAModel
enum SequentialInputSum {
    struct Configuration {
        @TLADomain(Sequences(of: IntRange(-1, through: 3))) package let input: [Int]
    }

    struct State {
        var pending: [Int]
        var total: Int = 0
        var log: [Int] = [Int]()
    }

    enum Action: String, CaseIterable, Sendable {
        case add
        case record
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SequentialInputSum") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                pending: .value(config.input))

            let sum = Algorithm(label: "SequentialInputSum") {
                While(Action.add, state.pending.count > 0) {
                    Assign(state.total, to: state.total + state.pending.head())
                    Assign(state.pending, to: state.pending.tail())
                }
                Do(Action.record) {
                    Assign(state.log, to: state.log.appending(state.total))
                }
            }
            sum
        }
    }
}

/// Doubles `value` three times. The larger start overflows on the second doubling.
@TLAModel
enum SequentialDoubling {
    struct State {
        var value: Int
        var rounds: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case grow
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialDoubling") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(SetExpr<Int>.literal(1, 2305843009213693952)))

            let doubling = Algorithm(label: "SequentialDoubling") {
                While(Action.grow, state.rounds < 3) {
                    Assign(state.value, to: state.value + state.value)
                    Assign(state.rounds, to: state.rounds + 1)
                }
            }
            doubling
        }
    }
}

/// The second step has two arms, and both can run.
@TLAModel
enum SequentialTwoArmStep {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case prepare
        case fork
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialTwoArmStep") { state in
            let algorithm = Algorithm(label: "SequentialTwoArmStep") {
                Do(Action.prepare) {
                    Assign(state.value, to: 1)
                }
                Do(Action.fork) {
                    Either {
                        Assign(state.value, to: 2)
                    } or: {
                        Assign(state.value, to: 3)
                    }
                }
            }
            algorithm
        }
    }
}

/// The second step chooses one of two members.
@TLAModel
enum SequentialTwoMemberChoice {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case prepare
        case pick
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialTwoMemberChoice") { state in
            let algorithm = Algorithm(label: "SequentialTwoMemberChoice") {
                Do(Action.prepare) {
                    Assign(state.value, to: 1)
                }
                Do(Action.pick) {
                    With(IntRange(2, through: 3)) { selected in Assign(state.value, to: selected) }
                }
            }
            algorithm
        }
    }
}

/// The second step waits for a value the first step never writes.
@TLAModel
enum SequentialBlockedStep {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case prepare
        case wait
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialBlockedStep") { state in
            let algorithm = Algorithm(label: "SequentialBlockedStep") {
                Do(Action.prepare) {
                    Assign(state.value, to: 1)
                }
                Do(Action.wait) {
                    Guard(state.value > 1)
                    Assign(state.value, to: 0)
                }
            }
            algorithm
        }
    }
}

/// Each step reads one script entry and changes a collection in one arm of a condition. An entry past the
/// end of `items` fails in its arm, and a large entry overflows `total` after the arms.
@TLAModel
enum ConditionalCollectionWrites {
    struct Configuration: Sendable {
        let script: [Int]
    }

    struct State {
        var items: [Int] = [5, 6, 7]
        var seen: Set<Int> = Set<Int>()
        var counts: [Int: Int] = [:]
        var cursor: Int = 0
        var total: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case apply
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ConditionalCollectionWrites") { state, config in
            Algorithm("ConditionalCollectionWrites", fairness: .weak) {
                While(Action.apply, state.cursor < config.script.count) {
                    state.cursor += 1
                    If(config.script[state.cursor] > 10) {
                        // A position past the end of `items` fails here.
                        state.items[config.script[state.cursor] - 10].set(state.total)
                        Assign(state.seen, to: state.seen.inserting(config.script[state.cursor]))
                    }.ElseIf(config.script[state.cursor] > 5) {
                        state.items.swapAt(config.script[state.cursor] - 5, state.items.count)
                        Assign(state.counts,
                               to: state.counts.updatingValue(state.items[1], forKey: config.script[state.cursor]))
                    }.ElseIf(config.script[state.cursor] > 0) {
                        state.items.append(state.total)
                        Assign(state.seen, to: state.seen.removing(config.script[state.cursor] + 10))
                    } else: {
                        // The whole value, in the arm beside the in-place writes of the same variable.
                        Assign(state.items, to: state.items.appending(state.total).appending(state.cursor))
                    }
                    state.total += config.script[state.cursor]
                }
            }
        }
    }
}

/// The shortest-trace breadth-first search of the engine-algorithms lane, without its properties: each
/// discovered state takes a `scan` and a `discover` step, and the trace walks back from the goal.
@TLAModel
enum BreadthFirstTraceSearch {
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
              named: "BreadthFirstTraceSearch") { (initialScope: SpecificationScope, config: Configuration.Fields) in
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

            Algorithm("BreadthFirstTraceSearch", fairness: .weak) {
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
            }
        }
    }
}

extension BreadthFirstTraceSearch.Configuration {
    /// A step limit no run reaches. Reading the initial states takes at most two steps for each and one
    /// to leave the loop. Each state is taken once, discovered once and put in the trace once, and each of
    /// those returns to a step that selects the next one. Each edge is read once.
    var stepBound: Int { 2 * initial.count + targets.count + 6 * stateCount + 8 }
}

/// `pick` has two arms, of which one can run, so the run sends it. The steps around it append to and
/// write `items` in its own buffer, before and after the machine's state takes the run's locals.
@TLAModel
enum SequentialSendBetweenInlineSteps {
    struct State {
        var items: [Int] = [Int]()
        var rounds: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case grow
        case finish
        case pick
        case mark
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialSendBetweenInlineSteps") { state in
            Algorithm("SequentialSendBetweenInlineSteps", fairness: .weak) {
                While(Action.grow, state.rounds < 4) {
                    state.items.append(state.rounds)
                    Goto(Action.pick)
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.pick) {
                    Either {
                        Guard(state.rounds % 2 == 0)
                        state.items.append(10)
                    } or: {
                        Guard(state.rounds % 2 == 1)
                        Assign(state.items, to: state.items.appending(20))
                    }
                }
                Do(Action.mark) {
                    state.items[1].set(state.rounds)
                    state.rounds += 1
                    Goto(Action.grow)
                }
            }
        }
    }
}
