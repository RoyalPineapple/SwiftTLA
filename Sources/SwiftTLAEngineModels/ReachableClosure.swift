import SwiftTLA
import SwiftTLAMacros

/// The nodes reachable from a set of seeds: the least set that contains the seeds and every successor
/// of its members.
///
/// Nodes are numbered from one. The edges that leave node `n` are positions `offsets[n] + 1` through
/// `offsets[n + 1]` of `targets`. A seed or an edge may repeat, and an edge may lead to its own source.
///
/// `admit` reads the seeds and `admitSeed` marks a new one. `take` removes the next node from the part
/// of `queue` after `head`; `scan` reads its next edge, and `discover` marks a target that is new and
/// records the node it was found from. The run ends when the queue is empty.
///
/// It replaces the hand-written search for recursive local operators in `CompiledLowerer`: a local
/// operator is recursive when it is reachable from the operators it references. Each line of that
/// code maps to a step (the seeds are the references of `start`):
///
///     var pending = Array(dependencies[start])              -> `admit`, `admitSeed`
///     while let current = pending.popLast() {               -> `take`
///         guard visited.insert(current).inserted            -> `discover` marks each node once
///         pending.append(contentsOf: dependencies[current]) -> `scan`, one edge a step
///     if current == start { return true }                   -> the caller reads `reached[start]`
///
/// The hand-written search stops when it meets `start`; this one finishes the closure. The answer is
/// the same: `start` is in the closure or it is not.
@TLAModel
enum ReachableClosure {
    struct Configuration: Sendable {
        let count: Int
        /// One entry for each node and one more: the number of edges that leave earlier nodes.
        let offsets: [Int]
        let targets: [Int]
        let seeds: [Int]
    }

    struct State {
        var reached: [Bool]
        /// The node each reached node was found from, or zero for a seed and for a node not reached.
        var foundFrom: [Int]
        /// Reached nodes in the order they were reached.
        var queue: [Int] = []
        /// Seeds read so far. The one read last is `seeds[admitted]`.
        var admitted: Int = 0
        /// Nodes taken from the queue so far. The one taken last is `queue[head]`.
        var head: Int = 0
        /// The position in `targets` of the edge read last.
        var edge: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case admit
        case take
        case finish
        case admitSeed
        case scan
        case discover
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ReachableClosure") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                reached: .value(SequenceMapping(length: config.count) { _ in false }),
                foundFrom: .value(SequenceMapping(length: config.count) { _ in 0 }))

            // One run of edges for each node, in node order, and every number in the graph is a node.
            Assume(
                config.count >= 0 && config.offsets.count == config.count + 1
                    && config.offsets[1] == 0 && config.offsets[config.count + 1] == config.targets.count
                    && IntRange(1, through: config.count).allSatisfy { number in
                        config.offsets[number] <= config.offsets[number + 1]
                    }
                    && IntRange(1, through: config.targets.count).allSatisfy { position in
                        config.targets[position] >= 1 && config.targets[position] <= config.count
                    }
                    && IntRange(1, through: config.seeds.count).allSatisfy { position in
                        config.seeds[position] >= 1 && config.seeds[position] <= config.count
                    }
            )

            Algorithm("ReachableClosure", fairness: .weak) {
                While(Action.admit, state.admitted < config.seeds.count) {
                    state.admitted += 1
                    If(!state.reached[config.seeds[state.admitted]]) {
                        Goto(Action.admitSeed)
                    }
                }
                While(Action.take, state.head < state.queue.count) {
                    state.head += 1
                    state.edge.set(config.offsets[state.queue[state.head]])
                    Goto(Action.scan)
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.admitSeed) {
                    state.reached[config.seeds[state.admitted]].set(true)
                    state.queue.append(config.seeds[state.admitted])
                    Goto(Action.admit)
                }
                Do(Action.scan) {
                    If(state.edge == config.offsets[state.queue[state.head] + 1]) {
                        Goto(Action.take)
                    }.ElseIf(!state.reached[config.targets[state.edge + 1]]) {
                        Goto(Action.discover)
                    } else: {
                        state.edge += 1
                        Goto(Action.scan)
                    }
                }
                Do(Action.discover) {
                    state.reached[config.targets[state.edge + 1]].set(true)
                    state.foundFrom[config.targets[state.edge + 1]].set(state.queue[state.head])
                    state.queue.append(config.targets[state.edge + 1])
                    state.edge += 1
                    Goto(Action.scan)
                }

                Invariant("cursorsStayInRange") {
                    state.reached.count == config.count && state.foundFrom.count == config.count
                        && state.admitted >= 0 && state.admitted <= config.seeds.count
                        && state.head >= 0 && state.head <= state.queue.count && state.queue.count <= config.count
                        && (state.head == 0
                            || (state.edge >= config.offsets[state.queue[state.head]]
                                && state.edge <= config.offsets[state.queue[state.head] + 1]))
                }
                // The queue holds exactly the reached nodes, each one once.
                Invariant("queueHoldsEachReachedNodeOnce") {
                    IntRange(1, through: state.queue.count).allSatisfy { position in
                        state.reached[state.queue[position]]
                            && state.queue.filter { number in number == state.queue[position] }.count == 1
                    }
                    && IntRange(1, through: config.count).allSatisfy { number in
                        !state.reached[number] || state.queue.contains(number)
                    }
                }
                // Least: a reached node is a seed, or it was found from a node reached before it, by an edge.
                Invariant("everyReachedNodeIsASeedOrFoundByAnEdge") {
                    IntRange(1, through: state.queue.count).allSatisfy { position in
                        (state.foundFrom[state.queue[position]] == 0 && config.seeds.contains(state.queue[position]))
                            || IntRange(1, through: position - 1).contains { earlier in
                                state.queue[earlier] == state.foundFrom[state.queue[position]]
                                    && IntRange(config.offsets[state.queue[earlier]] + 1,
                                                through: config.offsets[state.queue[earlier] + 1]).contains { edge in
                                        config.targets[edge] == state.queue[position]
                                    }
                            }
                    }
                }
                // Every edge of a node taken before the current one, and every edge of the current one read
                // so far, leads to a reached node.
                Invariant("readEdgesLeadToReachedNodes") {
                    IntRange(1, through: state.head - 1).allSatisfy { position in
                        IntRange(config.offsets[state.queue[position]] + 1,
                                 through: config.offsets[state.queue[position] + 1]).allSatisfy { edge in
                            state.reached[config.targets[edge]]
                        }
                    }
                    && (state.head == 0
                        || IntRange(config.offsets[state.queue[state.head]] + 1, through: state.edge).allSatisfy { edge in
                            state.reached[config.targets[edge]]
                        })
                }
                // The closure: when the run ends every seed is reached and every edge of a reached node
                // leads to a reached node. With the invariant before, it is the least such set.
                Invariant("finishedSetContainsTheSeedsAndIsClosed") {
                    !Finished() || (
                        IntRange(1, through: config.seeds.count).allSatisfy { position in
                            state.reached[config.seeds[position]]
                        }
                        && IntRange(1, through: config.count).allSatisfy { number in
                            !state.reached[number]
                                || IntRange(config.offsets[number] + 1, through: config.offsets[number + 1])
                                    .allSatisfy { edge in state.reached[config.targets[edge]] }
                        }
                    )
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

extension ReachableClosure.Configuration {
    /// Nodes numbered from one: `successors[n - 1]` lists the targets of the edges that leave node `n`.
    init(successors: [[Int]], seeds: [Int]) {
        self.init(count: successors.count,
                  offsets: successors.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(successors.joined()), seeds: seeds)
    }

    /// A step limit no run reaches. Reading the seeds takes at most two steps for each and one to leave
    /// the loop. Each node is taken once and discovered once, and each edge is read once.
    var stepBound: Int { 2 * seeds.count + 2 * targets.count + 4 * count + 6 }
}
