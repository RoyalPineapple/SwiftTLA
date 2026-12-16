import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// The nodes reachable from seeds, over numbered nodes: the algorithm of the former engine model
/// `ReachableClosure`, kept here as the array baseline of the generic-model run-time benchmark.
///
/// Nodes are numbered from one. The edges that leave node `n` are positions `offsets[n] + 1` through
/// `offsets[n + 1]` of `targets`.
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
              named: "NumberedClosure") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                reached: .value(SequenceMapping(length: config.count) { _ in false }))

            Algorithm("NumberedClosure", fairness: .weak) {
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
                    state.queue.append(config.targets[state.edge + 1])
                    state.edge += 1
                    Goto(Action.scan)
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
              named: "KeyedClosure") { state, config in
            Algorithm("KeyedClosure", fairness: .weak) {
                While(Action.admit, state.admitted < config.seeds.count) {
                    state.admitted += 1
                    If(!state.reached.contains(config.seeds[state.admitted])) {
                        Goto(Action.admitSeed)
                    }
                }
                While(Action.take, state.head < state.queue.count) {
                    state.head += 1
                    state.edge.set(0)
                    Goto(Action.scan)
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.admitSeed) {
                    state.reached.insert(config.seeds[state.admitted])
                    state.queue.append(config.seeds[state.admitted])
                    Goto(Action.admit)
                }
                Do(Action.scan) {
                    If(state.edge == config.successors[state.queue[state.head]].count) {
                        Goto(Action.take)
                    }.ElseIf(!state.reached.contains(config.successors[state.queue[state.head]][state.edge + 1])) {
                        Goto(Action.discover)
                    } else: {
                        state.edge += 1
                        Goto(Action.scan)
                    }
                }
                Do(Action.discover) {
                    state.reached.insert(config.successors[state.queue[state.head]][state.edge + 1])
                    state.queue.append(config.successors[state.queue[state.head]][state.edge + 1])
                    state.edge += 1
                    Goto(Action.scan)
                }
            }
        }
    }
}
