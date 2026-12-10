import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLAEngineModels

/// A directed graph as plain Swift keeps it: states are numbered from zero, and `successors[state]`
/// lists the targets of its edges in order. An edge may repeat and may lead to its own source.
struct NumberedGraph: Sendable, CustomStringConvertible {
    var successors: [[Int]]
    var initial: [Int]

    var description: String { "successors \(successors), initial \(initial)" }

    /// The model's configuration for this graph: states numbered from one, edges in one array.
    func configuration(goal: Int?) -> ShortestTraceSearch.Configuration {
        var offsets = [0]
        for targets in successors { offsets.append(offsets[offsets.count - 1] + targets.count) }
        return .init(stateCount: successors.count, offsets: offsets,
                     targets: successors.flatMap { $0.map { $0 + 1 } },
                     initial: initial.map { $0 + 1 }, goal: goal.map { $0 + 1 } ?? 0)
    }

    /// Every graph on `count` states with no repeated edge, with every set of initial states.
    static func all(count: Int) -> [NumberedGraph] {
        var graphs: [NumberedGraph] = []
        for edges in 0..<(1 << (count * count)) {
            let successors = (0..<count).map { source in
                (0..<count).filter { target in edges & (1 << (source * count + target)) != 0 }
            }
            for chosen in 0..<(1 << count) {
                graphs.append(.init(successors: successors, initial: (0..<count).filter { chosen & (1 << $0) != 0 }))
            }
        }
        return graphs
    }
}

/// `ShortestTraceSearch` with one defect: a discovered state gets the level of the state it was found
/// from, not one more. It differs from the model in the first line of `discover` only.
@TLAModel
enum LevelKeepingTraceSearch {
    struct Configuration: Sendable {
        let stateCount: Int
        let offsets: [Int]
        let targets: [Int]
        let initial: [Int]
        let goal: Int
    }

    struct State {
        var level: [Int]
        var parent: [Int]
        var parentEdge: [Int]
        var queue: [Int] = [Int]()
        var admitted: Int = 0
        var head: Int = 0
        var edge: Int = 0
        var found: Bool = false
        var trace: [Int] = [Int]()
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
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "LevelKeepingTraceSearch") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                level: .value(SequenceMapping(length: config.stateCount) { index in 0 }),
                parent: .value(SequenceMapping(length: config.stateCount) { index in 0 }),
                parentEdge: .value(SequenceMapping(length: config.stateCount) { index in 0 }))

            Algorithm("LevelKeepingTraceSearch", fairness: .weak) {
                While(Action.admit, state.admitted < config.initial.count) {
                    state.admitted += 1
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
                    state.level[config.targets[state.edge + 1]].set(state.level[state.queue[state.head]])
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
                Invariant("finishedTraceReachesAnInitialState") {
                    !Finished() || (
                        (!state.found && state.trace.count == 0)
                            || (state.found && state.trace.count == state.level[config.goal]
                                && state.level[state.trace[state.trace.count]] == 1)
                    )
                }
            }
        }
    }
}
