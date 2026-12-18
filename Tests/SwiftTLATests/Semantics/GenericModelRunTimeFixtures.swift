import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// The nodes reachable from seeds, over numbered nodes: the algorithm of the former engine model
/// `ReachableClosure`, kept here as the array baseline of the generic-model run-time benchmark.
///
/// Nodes are numbered from one. The edges that leave node `n` are positions `offsets[n] + 1` through
/// `offsets[n + 1]` of `targets`. `admit` reads one seed at each step and visits it if it is new. `scan`
/// then reads one edge of the node at position `head + 1` of `queue` at each step, where `edge` counts the
/// edges of that node already read, and visits a new target. When the node has no edge left, `scan` moves
/// to the next node in the queue.
@TLAModel(.fixture)
enum NumberedClosure {
    @_FixtureConfiguration struct Configuration: Sendable {
        let count: Int
        let offsets: [Int]
        let targets: [Int]
        let seeds: [Int]
    }

    @_FixtureState struct State {
        var reached: [Bool]
        var queue: [Int] = []
        var admitted: Int = 0
        var head: Int = 0
        var edge: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case admit
        case scan
        case finish
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "NumberedClosure") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                reached: .value(SequenceMapping(length: config.count) { _ in false }))

            Algorithm("NumberedClosure", fairness: .weak) {
                While(Action.admit, state.admitted < config.seeds.count) {
                    state.admitted += 1
                    If(!state.reached[config.seeds[state.admitted]]) {
                        state.reached[config.seeds[state.admitted]].set(true)
                        state.queue.append(config.seeds[state.admitted])
                    }
                }
                While(Action.scan, state.head < state.queue.count) {
                    If(state.edge < config.offsets[state.queue[state.head + 1] + 1]
                        - config.offsets[state.queue[state.head + 1]]) {
                        If(!state.reached[config.targets[config.offsets[state.queue[state.head + 1]] + state.edge + 1]]) {
                            state.reached[config.targets[config.offsets[state.queue[state.head + 1]] + state.edge + 1]].set(true)
                            state.queue.append(config.targets[config.offsets[state.queue[state.head + 1]] + state.edge + 1])
                        }
                        state.edge += 1
                    } else: {
                        state.head += 1
                        state.edge.set(0)
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
            }
        }
    }
}

/// The same algorithm over keys: a set of reached keys and a dictionary from each key to its successors.
/// Each step matches the step of the same name in `NumberedClosure`.
@TLAModel(.fixture)
enum KeyedClosure<Key: TLAKey> {
    @_FixtureConfiguration struct Configuration: Sendable {
        let successors: [Key: [Key]]
        let seeds: [Key]
    }

    @_FixtureState struct State {
        var reached: Set<Key> = []
        var queue: [Key] = []
        var admitted: Int = 0
        var head: Int = 0
        var edge: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case admit
        case scan
        case finish
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "KeyedClosure") { state, config in
            Algorithm("KeyedClosure", fairness: .weak) {
                While(Action.admit, state.admitted < config.seeds.count) {
                    state.admitted += 1
                    If(!state.reached.contains(config.seeds[state.admitted])) {
                        state.reached.insert(config.seeds[state.admitted])
                        state.queue.append(config.seeds[state.admitted])
                    }
                }
                While(Action.scan, state.head < state.queue.count) {
                    If(state.edge < config.successors[state.queue[state.head + 1]].count) {
                        If(!state.reached.contains(config.successors[state.queue[state.head + 1]][state.edge + 1])) {
                            state.reached.insert(config.successors[state.queue[state.head + 1]][state.edge + 1])
                            state.queue.append(config.successors[state.queue[state.head + 1]][state.edge + 1])
                        }
                        state.edge += 1
                    } else: {
                        state.head += 1
                        state.edge.set(0)
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
            }
        }
    }
}
