import SwiftTLA
import SwiftTLAMacros

/// Value numbering of a numbered DAG: two nodes get the same class when they have the same code and
/// their children, in order, have the same classes.
///
/// Nodes are numbered from one. The children of node `n` are positions `offsets[n] + 1` through
/// `offsets[n + 1]` of `targets`, in order; a child may repeat. `code[n]` is the node's operation and
/// type, numbered from one; zero marks a node that gets no class. A node whose children do not all
/// have a class gets none either.
///
/// The walk is depth first from each root in turn, children in order, and visits each node once.
/// Meeting a visited node again adds one use to its class, if it has one, without walking below it.
/// After its children, a node is numbered: its key is its code followed by its children's classes;
/// a new key starts a class. Each numbered node adds one use to its class and goes to the end of
/// `order`. A class's cost is zero without children, and otherwise one plus its children's costs,
/// capped at four after each child.
///
/// It replaces the first loop of the hand-written `ExpressionOutlining` initializer, whose nodes are
/// the distinct expression trees under the roots. Each line of that code maps to a step:
///
///     var pending = roots.reversed().map { ($0, false) }        -> `admit`, one root a step
///     if !visited.insert(node).inserted {
///         if let number = values[node] { counts[number] += 1 }  -> `admit` and `descend`
///     pending.append(contentsOf: node.children ...)             -> `descend`, one child a step
///     guard node.resultType == ..., switch node.operation       -> the caller's `code`, zero to skip
///     let children = node.children.compactMap { values[$0] }    -> `number` tests every child
///     if let existing = numbers[key] ... else { number = groups.count ... } -> `number`
///     costs.append(children.reduce(...) { min(4, $0 + costs[$1]) })         -> `price`, one child a step
///     values[node] = number; groups[number].append(node); counts[number] += 1 -> `record`
@TLAModel
package enum ValueNumbering {
    package struct Configuration: Sendable {
        package let count: Int
        package let code: [Int]
        /// One entry for each node and one more: the number of children of earlier nodes.
        package let offsets: [Int]
        package let targets: [Int]
        package let roots: [Int]
    }

    package struct State {
        package var visited: [Bool]
        /// Each node's class, or zero.
        package var value: [Int]
        /// The nodes being walked, the last one deepest, and the position in `targets` of the child
        /// each one read last.
        package var frames: [Int] = []
        package var cursors: [Int] = []
        /// Roots read so far.
        package var admitted: Int = 0
        /// The class of each key.
        package var classes: [[Int]: Int] = [:]
        package var counts: [Int] = []
        package var costs: [Int] = []
        /// Numbered nodes in the order they were numbered.
        package var order: [Int] = []
        /// The node being numbered, its class, and the position in `targets` of the child priced last.
        package var node: Int = 0
        package var number: Int = 0
        package var edge: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case admit
        case finish
        case descend
        case number
        case price
        case record
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ValueNumbering") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                visited: .value(SequenceMapping(length: config.count) { _ in false }),
                value: .value(SequenceMapping(length: config.count) { _ in 0 }))

            // One run of children for each node, in node order, and every number in the graph is a node.
            // Expression trees have no cycle. On a cycle the walk still ends: a node on it is still open
            // when the walk meets it again, so no node on the cycle gets a class.
            Assume(
                config.count >= 0 && config.code.count == config.count && config.offsets.count == config.count + 1
                    && config.offsets[1] == 0 && config.offsets[config.count + 1] == config.targets.count
                    && IntRange(1, through: config.count).allSatisfy { node in
                        config.offsets[node] <= config.offsets[node + 1] && config.code[node] >= 0
                    }
                    && IntRange(1, through: config.targets.count).allSatisfy { position in
                        config.targets[position] >= 1 && config.targets[position] <= config.count
                    }
                    && IntRange(1, through: config.roots.count).allSatisfy { position in
                        config.roots[position] >= 1 && config.roots[position] <= config.count
                    }
            )

            Algorithm("ValueNumbering", fairness: .weak) {
                While(Action.admit, state.admitted < config.roots.count) {
                    state.admitted += 1
                    If(state.visited[config.roots[state.admitted]]) {
                        If(state.value[config.roots[state.admitted]] > 0) {
                            state.counts[state.value[config.roots[state.admitted]]] += 1
                        }
                    } else: {
                        state.visited[config.roots[state.admitted]].set(true)
                        state.frames.append(config.roots[state.admitted])
                        state.cursors.append(config.offsets[config.roots[state.admitted]])
                        Goto(Action.descend)
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.descend) {
                    If(state.frames.count == 0) {
                        Goto(Action.admit)
                    }.ElseIf(state.cursors[state.cursors.count] == config.offsets[state.frames[state.frames.count] + 1]) {
                        state.node.set(state.frames[state.frames.count])
                        state.frames.set(state.frames.prefix(length: state.frames.count - 1))
                        state.cursors.set(state.cursors.prefix(length: state.cursors.count - 1))
                        Goto(Action.number)
                    }.ElseIf(state.visited[config.targets[state.cursors[state.cursors.count] + 1]]) {
                        If(state.value[config.targets[state.cursors[state.cursors.count] + 1]] > 0) {
                            state.counts[state.value[config.targets[state.cursors[state.cursors.count] + 1]]] += 1
                        }
                        state.cursors[state.cursors.count] += 1
                        Goto(Action.descend)
                    } else: {
                        // A step assigns each variable once, as a PlusCal label does: the cursor advances
                        // and the child's frame is pushed in one assignment.
                        let child = config.targets[state.cursors[state.cursors.count] + 1]
                        state.visited[child].set(true)
                        state.frames.append(child)
                        state.cursors.set(state.cursors.prefix(length: state.cursors.count - 1)
                            .appending(state.cursors[state.cursors.count] + 1).appending(config.offsets[child]))
                        Goto(Action.descend)
                    }
                }
                Do(Action.number) {
                    If(config.code[state.node] == 0
                        || !IntRange(config.offsets[state.node] + 1, through: config.offsets[state.node + 1])
                            .allSatisfy { position in state.value[config.targets[position]] > 0 }) {
                        Goto(Action.descend)
                    }.ElseIf(state.classes.keys.contains(
                        SequenceMapping(length: config.offsets[state.node + 1] - config.offsets[state.node]) { child in
                            state.value[config.targets[config.offsets[state.node] + child]]
                        }.prepending(config.code[state.node]))) {
                        state.number.set(state.classes[
                            SequenceMapping(length: config.offsets[state.node + 1] - config.offsets[state.node]) { child in
                                state.value[config.targets[config.offsets[state.node] + child]]
                            }.prepending(config.code[state.node])])
                        Goto(Action.record)
                    } else: {
                        state.number.set(state.counts.count + 1)
                        state.classes.updateValue(state.number, forKey:
                            SequenceMapping(length: config.offsets[state.node + 1] - config.offsets[state.node]) { child in
                                state.value[config.targets[config.offsets[state.node] + child]]
                            }.prepending(config.code[state.node]))
                        state.counts.append(0)
                        state.costs.append(If(config.offsets[state.node] == config.offsets[state.node + 1], then: 0, else: 1))
                        state.edge.set(config.offsets[state.node])
                        Goto(Action.price)
                    }
                }
                Do(Action.price) {
                    If(state.edge == config.offsets[state.node + 1]) {
                        Goto(Action.record)
                    } else: {
                        state.edge += 1
                        state.costs[state.number].set(If(
                            state.costs[state.number] + state.costs[state.value[config.targets[state.edge]]] < 4,
                            then: state.costs[state.number] + state.costs[state.value[config.targets[state.edge]]],
                            else: 4))
                        Goto(Action.price)
                    }
                }
                Do(Action.record) {
                    state.value[state.node].set(state.number)
                    state.counts[state.number] += 1
                    state.order.append(state.node)
                    Goto(Action.descend)
                }

                Invariant("cursorsStayInRange") {
                    state.visited.count == config.count && state.value.count == config.count
                        && state.frames.count == state.cursors.count && state.frames.count <= config.count
                        && state.admitted >= 0 && state.admitted <= config.roots.count
                        && state.counts.count == state.costs.count && state.counts.count <= config.count
                        && state.order.count <= config.count
                        && IntRange(1, through: state.frames.count).allSatisfy { depth in
                            state.cursors[depth] >= config.offsets[state.frames[depth]]
                                && state.cursors[depth] <= config.offsets[state.frames[depth] + 1]
                        }
                }
                // The walk holds a path: each frame is a visited, unnumbered child of the frame before, the one
                // its cursor read last, and no node is on the path twice.
                Invariant("walkIsAPathOfOpenNodes") {
                    IntRange(1, through: state.frames.count).allSatisfy { depth in
                        state.visited[state.frames[depth]] && state.value[state.frames[depth]] == 0
                            && !state.order.contains(state.frames[depth])
                            && (depth == 1 || config.targets[state.cursors[depth - 1]] == state.frames[depth])
                            && IntRange(depth + 1, through: state.frames.count).allSatisfy { deeper in
                                state.frames[deeper] != state.frames[depth]
                            }
                    }
                }
                // Each numbered node is in `order` once, has a code, and has the class of its key; every
                // class has a numbered node, and two classes have different keys.
                Invariant("classesAreTheKeysOfNumberedNodes") {
                    IntRange(1, through: state.order.count).allSatisfy { position in
                        state.visited[state.order[position]] && config.code[state.order[position]] > 0
                            && state.value[state.order[position]] >= 1
                            && state.value[state.order[position]] <= state.counts.count
                            && state.order.filter { other in other == state.order[position] }.count == 1
                            && state.classes[
                                SequenceMapping(length: config.offsets[state.order[position] + 1]
                                                    - config.offsets[state.order[position]]) { child in
                                    state.value[config.targets[config.offsets[state.order[position]] + child]]
                                }.prepending(config.code[state.order[position]])] == state.value[state.order[position]]
                    }
                    && IntRange(1, through: config.count).allSatisfy { node in
                        state.value[node] == 0 || state.order.contains(node)
                    }
                    && state.classes.keys.count == state.counts.count
                    && state.classes.keys.allSatisfy { key in
                        state.classes[key] >= 1 && state.classes[key] <= state.counts.count
                    }
                }
                // A node is numbered only after its children: every child of a numbered node has a class
                // that was there before the node's own.
                Invariant("childrenAreNumberedFirst") {
                    IntRange(1, through: state.order.count).allSatisfy { position in
                        IntRange(config.offsets[state.order[position]] + 1,
                                 through: config.offsets[state.order[position] + 1]).allSatisfy { edge in
                            IntRange(1, through: position - 1).contains { earlier in
                                state.order[earlier] == config.targets[edge]
                            }
                        }
                    }
                }
                // A class's cost is zero without children, and otherwise at least one and at most four.
                Invariant("costsAreCapped") {
                    IntRange(1, through: state.costs.count).allSatisfy { number in
                        state.costs[number] >= 0 && state.costs[number] <= 4
                    }
                }
                // When the run ends, every node under a root is visited, and a node with a code whose
                // children all have classes has a class itself.
                Invariant("finishedRunNumbersEveryEligibleNode") {
                    !Finished() || (
                        state.frames.count == 0
                            && IntRange(1, through: config.roots.count).allSatisfy { position in
                                state.visited[config.roots[position]]
                            }
                            && IntRange(1, through: config.count).allSatisfy { node in
                                !state.visited[node] || (
                                    IntRange(config.offsets[node] + 1, through: config.offsets[node + 1])
                                        .allSatisfy { edge in state.visited[config.targets[edge]] }
                                    && ((state.value[node] > 0)
                                        == (config.code[node] > 0
                                            && IntRange(config.offsets[node] + 1, through: config.offsets[node + 1])
                                                .allSatisfy { edge in state.value[config.targets[edge]] > 0 })))
                            }
                    )
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

extension ValueNumbering.Configuration {
    /// Nodes numbered from one: `children[n - 1]` lists the children of node `n` in order, and
    /// `code[n - 1]` its code.
    package init(code: [Int], children: [[Int]], roots: [Int]) {
        self.init(count: code.count, code: code,
                  offsets: children.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(children.joined()), roots: roots)
    }

    /// A step limit no run reaches. Reading the roots takes a step for each and one more. Each node is
    /// entered once and left once; each child position is read once and priced at most once; each
    /// numbered node takes a `number` and a `record`.
    package var stepBound: Int { 2 * roots.count + 2 * targets.count + 4 * count + 6 }
}
