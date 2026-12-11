import SwiftTLA
import SwiftTLAMacros

/// A depth-first search from a root: the nodes it reaches in the order it finishes them (post-order),
/// or the first cycle it meets.
///
/// Nodes are numbered from one. The edges that leave node `n` are positions `offsets[n] + 1` through
/// `offsets[n + 1]` of `targets`, read in that order. An edge may repeat and may lead to its own source.
///
/// The search is the recursive one: entering a node pushes it on the stack and reads its edges in
/// order. An edge to a node not yet entered enters it; an edge to a node already finished is skipped; an
/// edge to a node on the stack closes a cycle, and the search stops. A node whose edges are all read is
/// finished: it is popped and appended to `order`. So every edge of a finished node leads to a node
/// finished before it.
///
/// Output: `preorder` (the nodes in the order they were entered), `order` (post-order), `edges` (the
/// positions in `targets` of the edges read, in the order they were read), `foundBy` (the edge each
/// node was entered by, zero for the root), and `cycle`, which is empty when the search finished the
/// root. A cycle starts at the node the closing edge leads to, follows the stack, and ends at that
/// node again.
///
/// The statements of a step run in order, and each reads what the ones before it wrote: `scan` names
/// the target `candidate` before it records the edge that entered it.
///
/// It replaces the recursive searches in `FormalModule.swift`. Each line of the module closure search
/// in `FormalModuleClosure.resolve` maps to a step (`visit` is the recursive function):
///
///     visit(root, path: [root.name])                         -> `start`
///     sourceByName[module.name] = source                     -> `enter`: `discovered`, `preorder`
///     active.append(module.name)                             -> `enter`: the stack
///     for imported in module.imports { edges.append(...)     -> `scan`, one edge a step; `edges`
///         try visit(imported, path: edgePath)                -> `scan` to `enter`; `foundBy` keeps the path
///     if let previousSource = sourceByName[module.name] { return }  -> `scan` skips a discovered node
///     if let cycleStart = active.firstIndex(of: module.name) -> `scan` meets a node on the stack
///         Array(active[cycleStart...]) + [module.name]       -> `copy`
///     defer { active.removeLast() }                          -> `leave`
///     entries.append(Entry(...))                             -> `leave`: `order`
///
/// and `TLAModuleBundle.validateDeclaredClosure` is the same search over module names.
@TLAModel
enum PostOrderClosure {
    struct Configuration: Sendable {
        let count: Int
        /// One entry for each node and one more: the number of edges that leave earlier nodes.
        let offsets: [Int]
        let targets: [Int]
        let root: Int
    }

    struct State {
        /// The position of each node in `preorder`, or zero for a node not entered.
        var discovered: [Int]
        /// The position of each node on the stack, or zero for a node not on it.
        var onStack: [Int]
        /// The position in `targets` of the edge each node read last.
        var cursor: [Int]
        /// The position in `targets` of the edge each node was entered by; zero for the root.
        var foundBy: [Int]
        /// The nodes entered and not finished: positions 1 through `depth`.
        var stack: [Int]
        var depth: Int = 0
        var preorder: [Int] = []
        var order: [Int] = []
        var edges: [Int] = []
        /// The node being entered, or the node a closing edge leads to.
        var candidate: Int = 0
        /// The position on the stack copied next into `cycle`.
        var copied: Int = 0
        var cycle: [Int] = []
    }

    enum Action: String, CaseIterable, Sendable {
        case start
        case finish
        case enter
        case scan
        case leave
        case copy
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "PostOrderClosure") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                discovered: .value(SequenceMapping(length: config.count) { _ in 0 }),
                onStack: .value(SequenceMapping(length: config.count) { _ in 0 }),
                cursor: .value(SequenceMapping(length: config.count) { _ in 0 }),
                foundBy: .value(SequenceMapping(length: config.count) { _ in 0 }),
                stack: .value(SequenceMapping(length: config.count) { _ in 0 }))

            // One run of edges for each node, in node order; every number in the graph is a node.
            Assume(
                config.count >= 1 && config.offsets.count == config.count + 1
                    && config.offsets[1] == 0 && config.offsets[config.count + 1] == config.targets.count
                    && IntRange(1, through: config.count).allSatisfy { number in
                        config.offsets[number] <= config.offsets[number + 1]
                    }
                    && IntRange(1, through: config.targets.count).allSatisfy { position in
                        config.targets[position] >= 1 && config.targets[position] <= config.count
                    }
                    && config.root >= 1 && config.root <= config.count
            )

            Algorithm("PostOrderClosure", fairness: .weak) {
                Do(Action.start) {
                    state.candidate.set(config.root)
                    Goto(Action.enter)
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.enter) {
                    state.depth += 1
                    state.stack[state.depth].set(state.candidate)
                    state.onStack[state.candidate].set(state.depth)
                    state.preorder.append(state.candidate)
                    state.discovered[state.candidate].set(state.preorder.count)
                    state.cursor[state.candidate].set(config.offsets[state.candidate])
                    Goto(Action.scan)
                }
                Do(Action.scan) {
                    If(state.cursor[state.stack[state.depth]] == config.offsets[state.stack[state.depth] + 1]) {
                        Goto(Action.leave)
                    }.ElseIf(state.onStack[config.targets[state.cursor[state.stack[state.depth]] + 1]] > 0) {
                        state.candidate.set(config.targets[state.cursor[state.stack[state.depth]] + 1])
                        state.cursor[state.stack[state.depth]].set(state.cursor[state.stack[state.depth]] + 1)
                        state.edges.append(state.cursor[state.stack[state.depth]])
                        state.copied.set(state.onStack[state.candidate])
                        Goto(Action.copy)
                    }.ElseIf(state.discovered[config.targets[state.cursor[state.stack[state.depth]] + 1]] > 0) {
                        state.cursor[state.stack[state.depth]].set(state.cursor[state.stack[state.depth]] + 1)
                        state.edges.append(state.cursor[state.stack[state.depth]])
                        Goto(Action.scan)
                    } else: {
                        state.candidate.set(config.targets[state.cursor[state.stack[state.depth]] + 1])
                        state.cursor[state.stack[state.depth]].set(state.cursor[state.stack[state.depth]] + 1)
                        state.edges.append(state.cursor[state.stack[state.depth]])
                        state.foundBy[state.candidate].set(state.cursor[state.stack[state.depth]])
                        Goto(Action.enter)
                    }
                }
                Do(Action.leave) {
                    state.order.append(state.stack[state.depth])
                    state.onStack[state.stack[state.depth]].set(0)
                    state.depth.set(state.depth - 1)
                    If(state.depth == 0) {
                        Goto(Action.finish)
                    } else: {
                        Goto(Action.scan)
                    }
                }
                Do(Action.copy) {
                    If(state.copied <= state.depth) {
                        state.cycle.append(state.stack[state.copied])
                        state.copied += 1
                        Goto(Action.copy)
                    } else: {
                        state.cycle.append(state.candidate)
                        Goto(Action.finish)
                    }
                }

                Invariant("cursorsStayInRange") {
                    state.discovered.count == config.count && state.onStack.count == config.count
                        && state.cursor.count == config.count && state.foundBy.count == config.count
                        && state.stack.count == config.count
                        && state.depth >= 0 && state.depth <= config.count
                        && state.preorder.count <= config.count && state.order.count <= state.preorder.count
                        && state.edges.count <= config.targets.count && state.cycle.count <= config.count + 1
                        && IntRange(1, through: config.count).allSatisfy { number in
                            state.discovered[number] == 0
                                || (state.cursor[number] >= config.offsets[number]
                                    && state.cursor[number] <= config.offsets[number + 1])
                        }
                }
                // The stack is a path of edges from the root, each node on it once, at its position.
                Invariant("stackIsAPathFromTheRoot") {
                    (state.depth == 0 || state.stack[1] == config.root)
                        && IntRange(1, through: state.depth).allSatisfy { position in
                            state.onStack[state.stack[position]] == position
                                && state.discovered[state.stack[position]] > 0
                        }
                        && IntRange(2, through: state.depth).allSatisfy { position in
                            state.foundBy[state.stack[position]] > config.offsets[state.stack[position - 1]]
                                && state.foundBy[state.stack[position]] <= state.cursor[state.stack[position - 1]]
                                && config.targets[state.foundBy[state.stack[position]]] == state.stack[position]
                        }
                        && IntRange(1, through: config.count).allSatisfy { number in
                            state.onStack[number] == 0
                                || (state.onStack[number] <= state.depth && state.stack[state.onStack[number]] == number)
                        }
                }
                // Each entered node is in the preorder once, at its position; each one but the root was
                // entered by an edge of a node entered before it.
                Invariant("everyEnteredNodeIsTheRootOrFoundByAnEdge") {
                    IntRange(1, through: state.preorder.count).allSatisfy { position in
                        state.discovered[state.preorder[position]] == position
                            && ((position == 1 && state.preorder[1] == config.root
                                    && state.foundBy[config.root] == 0)
                                || (state.foundBy[state.preorder[position]] > 0
                                    && config.targets[state.foundBy[state.preorder[position]]] == state.preorder[position]
                                    && IntRange(1, through: position - 1).contains { earlier in
                                        state.foundBy[state.preorder[position]] > config.offsets[state.preorder[earlier]]
                                            && state.foundBy[state.preorder[position]]
                                                <= config.offsets[state.preorder[earlier] + 1]
                                    }))
                    }
                    && IntRange(1, through: config.count).allSatisfy { number in
                        state.discovered[number] >= 0 && state.discovered[number] <= state.preorder.count
                    }
                }
                // The edges read are the first edges of each entered node up to its cursor, each once.
                Invariant("edgesHoldEachReadEdgeOnce") {
                    IntRange(1, through: state.edges.count).allSatisfy { position in
                        state.edges.filter { edge in edge == state.edges[position] }.count == 1
                            && IntRange(1, through: config.count).contains { number in
                                state.discovered[number] > 0 && state.edges[position] > config.offsets[number]
                                    && state.edges[position] <= state.cursor[number]
                            }
                    }
                    && IntRange(1, through: config.count).allSatisfy { number in
                        state.discovered[number] == 0
                            || IntRange(config.offsets[number] + 1, through: state.cursor[number]).allSatisfy { edge in
                                state.edges.contains(edge)
                            }
                    }
                }
                // Post-order: each finished node is in the order once, off the stack, and every edge it
                // has leads to a node finished before it. Every entered node off the stack is finished.
                Invariant("everyEdgeOfAFinishedNodeLeadsToAnEarlierOne") {
                    IntRange(1, through: state.order.count).allSatisfy { position in
                        state.discovered[state.order[position]] > 0 && state.onStack[state.order[position]] == 0
                            && state.order.filter { number in number == state.order[position] }.count == 1
                            && IntRange(config.offsets[state.order[position]] + 1,
                                        through: config.offsets[state.order[position] + 1]).allSatisfy { edge in
                                IntRange(1, through: position - 1).contains { earlier in
                                    state.order[earlier] == config.targets[edge]
                                }
                            }
                    }
                    && IntRange(1, through: config.count).allSatisfy { number in
                        state.discovered[number] == 0 || state.onStack[number] > 0 || state.order.contains(number)
                    }
                }
                // A finished run finished every node it entered, and they are closed under edges: the
                // nodes reachable from the root. Or it found a cycle of nodes on the stack: it starts and
                // ends at the same node, and each next node is a target of an edge of the one before.
                Invariant("finishedRunHasAnOrderOrACycle") {
                    !Finished() || (
                        state.cycle.count == 0 && state.depth == 0 && state.order.count == state.preorder.count
                            && IntRange(1, through: state.preorder.count).allSatisfy { position in
                                IntRange(config.offsets[state.preorder[position]] + 1,
                                         through: config.offsets[state.preorder[position] + 1]).allSatisfy { edge in
                                    state.discovered[config.targets[edge]] > 0
                                }
                            })
                        || (state.cycle.count >= 2 && state.cycle[1] == state.cycle[state.cycle.count]
                            && IntRange(1, through: state.cycle.count).allSatisfy { position in
                                state.onStack[state.cycle[position]] > 0
                            }
                            && IntRange(1, through: state.cycle.count - 1).allSatisfy { position in
                                IntRange(config.offsets[state.cycle[position]] + 1,
                                         through: config.offsets[state.cycle[position] + 1]).contains { edge in
                                    config.targets[edge] == state.cycle[position + 1]
                                }
                            })
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

extension PostOrderClosure.Configuration {
    /// Nodes numbered from one: `successors[n - 1]` lists the targets of the edges that leave node `n`, in
    /// the order the search reads them.
    init(successors: [[Int]], root: Int) {
        self.init(count: successors.count,
                  offsets: successors.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(successors.joined()), root: root)
    }

    /// A step limit no run reaches. `start` and the end take three steps. Each node is entered and left
    /// once, and its last `scan` leads to `leave`; each edge is scanned once; the cycle copies at most
    /// one step for each node and one more.
    var stepBound: Int { 4 * count + targets.count + 6 }
}
