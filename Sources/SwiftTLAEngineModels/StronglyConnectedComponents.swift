import SwiftTLA
import SwiftTLAMacros

/// The strongly connected components of a finished graph of numbered states, by Tarjan's algorithm.
///
/// States are numbered from one. The edges that leave state `s` are positions `offsets[s] + 1` through
/// `offsets[s + 1]` of `targets`, read in that order. An edge may repeat and may lead to its own source.
///
/// Output: `component[s]` for every state, the number of the component it belongs to, and `components`,
/// how many there are. Components are numbered in the order they are finished, which is a reverse
/// topological order: an edge that leaves a component leads to a component with a smaller number.
///
/// Depth-first search starts from each state not yet discovered, in number order (`nextRoot`).
/// `discover` gives a state the next index, makes its lowlink that index, pushes it on the stack and
/// makes it `current`, the state whose edges are read; `parent` keeps the state it was discovered from,
/// so the search path is the chain of parents from `current`. `scan` reads the next edge of `current`:
/// a new target is discovered; a target that is still open (discovered and in no finished component,
/// which is exactly a state on the stack) can lower `current`'s lowlink to its index. When every edge of
/// `current` is read, `current` is the root of a component if its lowlink is its own index; `pop` then
/// moves the stack down to it, gives each popped state the next component number and counts the
/// component when it pops `current`. `return` lowers the
/// parent's lowlink to `current`'s and goes back to the parent, or to `nextRoot` from a root.
///
/// The stack is an array of `count` entries; `top` says how many are in use, so pushing and popping
/// write one element. A step that branches writes its array elements inside the branches: the
/// generated run changes an array's own buffer for an element write in a branch or in a step without
/// branches, and copies the array for one written before the branches. Recursion is the chain of parents, and each state keeps the position of the last
/// edge it has read (`cursor`).
///
/// The steps of `LivenessChecker.stronglyConnectedComponents` before this machine replaced it, and
/// where each one is here (the caller numbers the allowed states in state order and lists for each one
/// the targets of its allowed edges in edge order):
///
/// | Statement of the hand-written code                                   | Here |
/// |----------------------------------------------------------------------|------|
/// | `for root in allowed.sorted(by: stateOrder) where indices[root] == nil` | `nextRoot`: `root += 1`, `index[root] == 0` |
/// | `discover(root)`, `discover(target)`: `indices[state] = indices.count` | `discover`: `discovered += 1`, `index[candidate] = discovered` |
/// | `stack.append(state)`, `onStack.insert(state)`                      | `discover`: `top += 1`, `stack[top] = candidate`; on the stack is `component == 0` |
/// | `pending.append((state, successors, index))`                         | `discover`: `lowlink[candidate] = discovered`, `cursor[candidate] = offsets[candidate]`, `parent[candidate] = current`, `current = candidate` |
/// | `let current = pending.count - 1`                                    | `current` |
/// | `if let target = pending[current].successors.popFirst()`            | `scan`: `cursor[current] < offsets[current + 1]`, `candidate = targets[cursor[current] + 1]`, `cursor[current] += 1` |
/// | `if let targetIndex = indices[target]`, `if onStack.contains(target)` | `scan`: `index[candidate] > 0`, `component[candidate] == 0` |
/// | `pending[current].lowlink = min(pending[current].lowlink, targetIndex)` | `scan`: when `index[candidate] < lowlink[current]` |
/// | `else { discover(target) }`                                         | `scan` goes to `discover` |
/// | `let completed = pending.removeLast()`                               | `scan` with every edge read; `return` moves `current` to its parent |
/// | `if completed.lowlink == indices[completed.state]`                  | `scan`: `lowlink[current] == index[current]` goes to `pop` |
/// | `while let node = stack.popLast()`, `onStack.remove(node)`, `component.insert(node)`, `if node == completed.state { break }` | `pop`: `candidate = stack[top]`, `component[candidate] = components`, `top -= 1`, until `candidate == current` |
/// | `components.append(component)`                                      | `pop`: `components += 1` with the last state of the component |
/// | `pending[parent].lowlink = min(pending[parent].lowlink, completed.lowlink)` | `return`: when `lowlink[current] < lowlink[parent[current]]` |
///
/// So the machine discovers the states in the same order, finishes the same components in the same
/// order, and the caller lists them in that order.
@TLAModel
enum StronglyConnectedComponents {
    struct Configuration: Sendable {
        let count: Int
        /// One entry for each state and one more: the number of edges that leave earlier states.
        let offsets: [Int]
        let targets: [Int]
    }

    struct State {
        /// The position of each state in the order of discovery, from one; zero for a state not discovered.
        var index: [Int]
        /// The smallest index of an open state that the search has found the state can reach, through
        /// the states discovered from it and one more edge. Zero for a state not discovered.
        var lowlink: [Int]
        /// The number of the finished component each state belongs to; zero while it is open or not
        /// discovered. A state popped from the stack carries the number of the component being finished,
        /// `components + 1`, until its last state is popped.
        var component: [Int]
        /// The state each state was discovered from; zero for a root of the search and a state not discovered.
        var parent: [Int]
        /// The position in `targets` of the last edge of each discovered state that has been read.
        var cursor: [Int]
        /// The open states in the order of discovery: positions one through `top`. Entries after `top`
        /// are stale.
        var stack: [Int]
        var top: Int = 0
        /// The number of states discovered so far, which is the index of the one discovered last.
        var discovered: Int = 0
        /// The number of finished components.
        var components: Int = 0
        /// The last state considered as a root of the search. Every state before it is discovered.
        var root: Int = 0
        /// The state whose edges are being read, zero between two searches.
        var current: Int = 0
        /// The state about to be discovered, the target of the edge read last, or the state popped last.
        var candidate: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case nextRoot
        case finish
        case discover
        case scan
        case pop
        // `return` is a Swift keyword.
        case leave
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "StronglyConnectedComponents") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                index: .value(SequenceMapping(length: config.count) { _ in 0 }),
                lowlink: .value(SequenceMapping(length: config.count) { _ in 0 }),
                component: .value(SequenceMapping(length: config.count) { _ in 0 }),
                parent: .value(SequenceMapping(length: config.count) { _ in 0 }),
                cursor: .value(SequenceMapping(length: config.count) { _ in 0 }),
                stack: .value(SequenceMapping(length: config.count) { _ in 0 }))

            // One run of edges for each state, in state order, and every number in the graph is a state.
            Assume(
                config.count >= 0 && config.offsets.count == config.count + 1
                    && config.offsets[1] == 0 && config.offsets[config.count + 1] == config.targets.count
                    && IntRange(1, through: config.count).allSatisfy { number in
                        config.offsets[number] <= config.offsets[number + 1]
                    }
                    && IntRange(1, through: config.targets.count).allSatisfy { position in
                        config.targets[position] >= 1 && config.targets[position] <= config.count
                    }
            )

            Algorithm("StronglyConnectedComponents", fairness: .weak) {
                While(Action.nextRoot, state.root < config.count) {
                    state.root += 1
                    If(state.index[state.root] == 0) {
                        state.candidate.set(state.root)
                        Goto(Action.discover)
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.discover) {
                    state.discovered += 1
                    state.index[state.candidate].set(state.discovered)
                    state.lowlink[state.candidate].set(state.discovered)
                    state.top += 1
                    state.stack[state.top].set(state.candidate)
                    state.parent[state.candidate].set(state.current)
                    state.cursor[state.candidate].set(config.offsets[state.candidate])
                    state.current.set(state.candidate)
                    Goto(Action.scan)
                }
                Do(Action.scan) {
                    If(state.cursor[state.current] == config.offsets[state.current + 1]) {
                        If(state.lowlink[state.current] == state.index[state.current]) {
                            Goto(Action.pop)
                        } else: {
                            Goto(Action.leave)
                        }
                    } else: {
                        state.candidate.set(config.targets[state.cursor[state.current] + 1])
                        If(state.index[state.candidate] == 0) {
                            state.cursor[state.current] += 1
                            Goto(Action.discover)
                        }.ElseIf(state.component[state.candidate] == 0
                                 && state.index[state.candidate] < state.lowlink[state.current]) {
                            state.cursor[state.current] += 1
                            state.lowlink[state.current].set(state.index[state.candidate])
                            Goto(Action.scan)
                        } else: {
                            state.cursor[state.current] += 1
                            Goto(Action.scan)
                        }
                    }
                }
                Do(Action.pop) {
                    state.candidate.set(state.stack[state.top])
                    If(state.candidate == state.current) {
                        state.component[state.candidate].set(state.components + 1)
                        state.top.set(state.top - 1)
                        state.components += 1
                        Goto(Action.leave)
                    } else: {
                        state.component[state.candidate].set(state.components + 1)
                        state.top.set(state.top - 1)
                        Goto(Action.pop)
                    }
                }
                Do(Action.leave) {
                    If(state.parent[state.current] == 0) {
                        state.current.set(0)
                        Goto(Action.nextRoot)
                    }.ElseIf(state.lowlink[state.current] < state.lowlink[state.parent[state.current]]) {
                        // The parent's lowlink is written while `current` still names the child.
                        state.lowlink[state.parent[state.current]].set(state.lowlink[state.current])
                        state.current.set(state.parent[state.current])
                        Goto(Action.scan)
                    } else: {
                        state.current.set(state.parent[state.current])
                        Goto(Action.scan)
                    }
                }

                Invariant("cursorsStayInRange") {
                    state.index.count == config.count && state.lowlink.count == config.count
                        && state.component.count == config.count && state.parent.count == config.count
                        && state.cursor.count == config.count && state.stack.count == config.count
                        && state.top >= 0 && state.top <= state.discovered && state.discovered <= config.count
                        && state.components >= 0 && state.components <= state.discovered
                        && state.root >= 0 && state.root <= config.count
                        && state.current >= 0 && state.current <= config.count
                        && state.candidate >= 0 && state.candidate <= config.count
                        && IntRange(1, through: config.count).allSatisfy { number in
                            state.index[number] == 0
                                || (state.cursor[number] >= config.offsets[number]
                                    && state.cursor[number] <= config.offsets[number + 1])
                        }
                }
                // Each discovered state has its own index, and the indices are one through `discovered`.
                Invariant("indicesNumberTheDiscoveredStates") {
                    IntRange(1, through: config.count).filter { number in state.index[number] > 0 }.count
                        == state.discovered
                        && IntRange(1, through: config.count).allSatisfy { number in
                            state.index[number] >= 0 && state.index[number] <= state.discovered
                                && (state.index[number] == 0
                                    || IntRange(1, through: config.count).allSatisfy { other in
                                        other == number || state.index[other] != state.index[number]
                                    })
                        }
                }
                // Every state before the root is discovered: a search starts at the first state not discovered.
                Invariant("statesBeforeTheRootAreDiscovered") {
                    IntRange(1, through: state.root - 1).allSatisfy { number in state.index[number] > 0 }
                }
                // The stack holds exactly the open states, each once, in the order of their indices.
                Invariant("stackHoldsExactlyTheOpenStates") {
                    IntRange(1, through: state.top).allSatisfy { position in
                        state.stack[position] >= 1 && state.stack[position] <= config.count
                            && state.index[state.stack[position]] > 0 && state.component[state.stack[position]] == 0
                            && (position == state.top
                                || state.index[state.stack[position]] < state.index[state.stack[position + 1]])
                    }
                    && IntRange(1, through: config.count).allSatisfy { number in
                        state.index[number] == 0 || state.component[number] > 0
                            || IntRange(1, through: state.top).contains { position in state.stack[position] == number }
                    }
                }
                // A lowlink is at most the state's own index and is the index of a state of the same component:
                // a state of a finished component names one of that component, and an open state or one being
                // popped names an open state or one being popped.
                Invariant("lowlinkNamesAStateOfTheSameComponent") {
                    IntRange(1, through: config.count).allSatisfy { number in
                        (state.index[number] == 0 && state.lowlink[number] == 0)
                            || (state.lowlink[number] >= 1 && state.lowlink[number] <= state.index[number]
                                && IntRange(1, through: config.count).contains { other in
                                    state.index[other] == state.lowlink[number]
                                        && (state.component[other] == state.component[number]
                                            || ((state.component[other] == 0
                                                    || state.component[other] == state.components + 1)
                                                && (state.component[number] == 0
                                                    || state.component[number] == state.components + 1)))
                                })
                    }
                }
                // The search path: `current` is discovered, and each state's parent was discovered before it and has
                // read the edge it was discovered by. Between two searches no state is open.
                Invariant("searchPathFollowsReadEdges") {
                    ((state.current == 0 && state.top == 0) || (state.current > 0 && state.index[state.current] > 0))
                    && IntRange(1, through: config.count).allSatisfy { number in
                        state.parent[number] == 0
                            || (state.index[number] > state.index[state.parent[number]]
                                && state.index[state.parent[number]] > 0
                                && IntRange(config.offsets[state.parent[number]] + 1,
                                            through: state.cursor[state.parent[number]]).contains { edge in
                                    config.targets[edge] == number
                                })
                    }
                }
                // Every edge read leads to a discovered state, except the one just read to a state about to be
                // discovered, and to an open one only if the reading state's
                // lowlink is at most the target's index.
                Invariant("readEdgesBoundTheLowlink") {
                    IntRange(1, through: config.count).allSatisfy { number in
                        state.index[number] == 0
                            || IntRange(config.offsets[number] + 1, through: state.cursor[number]).allSatisfy { edge in
                                (state.index[config.targets[edge]] == 0 && config.targets[edge] == state.candidate
                                    && number == state.current && edge == state.cursor[number])
                                || (state.index[config.targets[edge]] > 0
                                    && (state.component[config.targets[edge]] > 0
                                        || state.component[number] > 0
                                        || state.lowlink[number] <= state.index[config.targets[edge]]))
                            }
                    }
                }
                // Components are numbered from one in the order they finish, and each has a state. States being
                // popped carry the number of the component they finish, one more than `components`.
                Invariant("componentNumbersAreDense") {
                    IntRange(1, through: config.count).allSatisfy { number in
                        state.component[number] >= 0 && state.component[number] <= state.components + 1
                            && (state.component[number] == 0 || state.index[number] > 0)
                    }
                    && IntRange(1, through: state.components).allSatisfy { number in
                        IntRange(1, through: config.count).contains { member in state.component[member] == number }
                    }
                }
                // Reverse topological order, and with it maximality: every edge that leaves a finished component
                // leads to a component finished before it. So no state outside a finished component can be
                // reached from it and also reach it.
                Invariant("edgesLeaveAFinishedComponentOnlyForEarlierOnes") {
                    IntRange(1, through: config.count).allSatisfy { number in
                        state.component[number] == 0 || state.component[number] > state.components
                            || IntRange(config.offsets[number] + 1, through: config.offsets[number + 1]).allSatisfy { edge in
                                state.component[config.targets[edge]] > 0
                                    && state.component[config.targets[edge]] <= state.component[number]
                            }
                    }
                }
                // A finished component is strongly connected: every nonempty part of it that is not all of it has
                // an edge to the rest of it. Otherwise the part would be closed and its states could not reach
                // the others.
                Invariant("finishedComponentsAreStronglyConnected") {
                    IntRange(1, through: state.components).allSatisfy { number in
                        Subsets(of: IntRange(1, through: config.count).filter { member in
                            state.component[member] == number
                        }).allSatisfy { part in
                            part.isEmpty
                                || part.count == IntRange(1, through: config.count).filter { member in
                                    state.component[member] == number
                                }.count
                                || part.contains { member in
                                    IntRange(config.offsets[member] + 1, through: config.offsets[member + 1]).contains { edge in
                                        state.component[config.targets[edge]] == number && !part.contains(config.targets[edge])
                                    }
                                }
                        }
                    }
                }
                // When the run ends every state is in a component and the stack is empty.
                Invariant("finishedRunPutsEveryStateInAComponent") {
                    !Finished() || (
                        state.top == 0 && state.current == 0
                            && IntRange(1, through: config.count).allSatisfy { number in state.component[number] > 0 }
                    )
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

extension StronglyConnectedComponents.Configuration {
    /// States numbered from one: `successors[s - 1]` lists the targets of the edges that leave state `s`,
    /// in the order the search reads them.
    init(successors: [[Int]]) {
        self.init(count: successors.count,
                  offsets: successors.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(successors.joined()))
    }

    /// A step limit no run reaches. `nextRoot` runs once for each state and once to leave the loop. Each
    /// state is discovered once, finishes its scan once, is popped once and is left once; each edge is
    /// read once.
    var stepBound: Int { targets.count + 6 * count + 4 }
}
