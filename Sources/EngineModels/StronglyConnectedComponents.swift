import SwiftTLA
import SwiftTLAMacros

/// Find the groups of states in a graph that can all reach each other, using Tarjan's algorithm.
///
/// ## Why this matters for liveness
///
/// An infinite behavior in a finite graph must revisit states. The liveness checker looks inside strongly connected components to find places where a behavior can keep walking and return to earlier states. A strongly connected component is a maximal group of states in which every state can reach every other. The fairness and cycle searches can then work with each component separately.
///
/// For example, consider states A and B with edges in both directions, and a one-way edge from B to C. A and B are one component and C is another. A and B can reach C. C has no way back to them. Tarjan's algorithm finishes the component containing C first.
///
/// ## Input and result
///
/// The caller numbers states from 1, in state order. The outgoing edges of state `s` occupy `offsets[s - 1]..<offsets[s]` in the Swift array `targets`, in edge order. An edge can repeat or point back to its own state.
///
/// The machine writes `component[s - 1]` for every state and `components` for the total number of components. A component ID starts at 1 and is assigned in finishing order. Zero means it has not been assigned. The finishing order is a reverse topological order: an edge to a different component leads to a component with a smaller number.
///
/// ## How Tarjan's search works
///
/// This is a depth-first search using two kinds of bookkeeping. The current search path follows `parent` links. A second stack contains all discovered states that have no finished component yet. A state can leave the search path and still wait on this second stack until its component is known.
///
/// - `nextRoot` takes the next state in number order that no walk has reached. `discover` gives it a new
///   discovery `index`, copies that number into `lowlink`, pushes the state on the stack and makes it `current`.
///   A discovery index of zero means unvisited.
/// - Each `walk` step makes one move. While `current` has an unread edge, it reads the next one: a new target is
///   discovered and the walk descends to it; an open target's discovery index can lower the current lowlink.
/// - The lowlink summarizes the earliest indexed open state reached by the explored part of the search. If every
///   edge of `current` has been read and its lowlink equals its own discovery index, the state is the root of a
///   finished component, and each `walk` step pops one state from the open stack, assigning it the next component
///   number, through that root.
/// - With every edge read and the component popped (or the state not a root), the walk returns to the parent,
///   passing the child's lowlink up and lowering the parent's value if needed. With no parent the walk ends and the
///   process goes back to `nextRoot`.
///
/// The model replaces recursive calls with the parent chain and records each state's edge position in `cursor`. Its stack has `count` entries and `top` identifies how many are in use. A push or pop can update the existing array buffer in the generated machine.
///
/// The invariants check discovery numbering and edge order, exact stack membership, search paths, and how scanned edges bound lowlinks. They check that finished components are strongly connected and numbered densely in finishing order. A finished run assigns every state. `terminates` checks that the search ends: the process is weakly fair, so its steps keep running, and each step discovers a state, reads an edge, pops a state or returns from one.
///
/// The steps of `LivenessChecker.stronglyConnectedComponents` before this machine replaced it, and
/// where each one is here (the caller numbers the allowed states in state order and lists for each one
/// the targets of its allowed edges in edge order):
///
/// | Statement of the hand-written code                                   | Here |
/// |----------------------------------------------------------------------|------|
/// | `for root in allowed.sorted(by: stateOrder) where indices[root] == nil` | `nextRoot`: `root = firstUndiscovered(from: root + 1, to: count + 1)` |
/// | `discover(root)`, `discover(target)`: `indices[state] = indices.count` | `discover`: `discovered += 1`, `index[state] = discovered` |
/// | `stack.append(state)`, `onStack.insert(state)`                      | `discover`: `top += 1`, `stack[top] = state`; on the stack is `component == 0` |
/// | `pending.append((state, successors, index))`                         | `discover`: `lowlink[state] = discovered`, `cursor[state] = offsets[state]`, `parent[state] = current`, `current = state` |
/// | `let current = pending.count - 1`                                    | `current` |
/// | `if let target = pending[current].successors.popFirst()`            | `walk`: `cursor[current] < offsets[current + 1]`, `candidate = targets[cursor[current] + 1]`, `cursor[current] += 1` |
/// | `if let targetIndex = indices[target]`, `if onStack.contains(target)` | `walk`: `index[candidate] > 0`, `component[candidate] == 0` |
/// | `pending[current].lowlink = min(pending[current].lowlink, targetIndex)` | `walk`: when `index[candidate] < lowlink[current]` |
/// | `else { discover(target) }`                                         | `walk` calls `discover` |
/// | `let completed = pending.removeLast()`                               | `walk` with every edge read: `current` moves to its parent |
/// | `if completed.lowlink == indices[completed.state]`                  | `walk`: `lowlink[current] == index[current]` pops |
/// | `while let node = stack.popLast()`, `onStack.remove(node)`, `component.insert(node)`, `if node == completed.state { break }` | `walk`, one state a step: `candidate = stack[top]`, `component[candidate] = components`, `top -= 1`, until `candidate == current` |
/// | `components.append(component)`                                      | `walk`: `components += 1` with the last state of the component |
/// | `pending[parent].lowlink = min(pending[parent].lowlink, completed.lowlink)` | `walk`: when `lowlink[current] < lowlink[parent[current]]` |
///
/// So the machine discovers the states in the same order, finishes the same components in the same
/// order, and the caller lists them in that order.
@TLAModel
package struct StronglyConnectedComponents {
    package let count: Int
    /// One entry for each state and one more: the number of edges that leave earlier states.
    package let offsets: [Int]
    package let targets: [Int]

    /// The position of each state in the order of discovery, from one; zero for a state not discovered.
    private(set) package var index: [Int]
    /// The smallest index of an open state that the search has found the state can reach, through
    /// the states discovered from it and one more edge. Zero for a state not discovered.
    private(set) package var lowlink: [Int]
    /// The number of the finished component each state belongs to; zero while it is open or not
    /// discovered. A state popped from the stack carries the number of the component being finished,
    /// `components + 1`, until its last state is popped.
    private(set) package var component: [Int]
    /// The state each state was discovered from; zero for a root of the search and a state not discovered.
    private(set) package var parent: [Int]
    /// The position in `targets` of the last edge of each discovered state that has been read.
    private(set) package var cursor: [Int]
    /// The open states in the order of discovery: positions one through `top`. Entries after `top`
    /// are stale.
    private(set) package var stack: [Int]
    private(set) package var top: Int = 0
    /// The number of states discovered so far, which is the index of the one discovered last.
    private(set) package var discovered: Int = 0
    /// The number of finished components.
    private(set) package var components: Int = 0
    /// The state the last walk started from, zero before the first. Every state before it is discovered.
    private(set) package var root: Int = 0
    /// The state whose edges are being read, zero between two walks.
    private(set) package var current: Int = 0
    /// The state discovered last, the target of the edge read last, or the state popped last.
    private(set) package var candidate: Int = 0

    init(count: Int, offsets: [Int], targets: [Int]) {
        self.count = count
        self.offsets = offsets
        self.targets = targets
        index = Array(repeating: 0, count: count)
        lowlink = Array(repeating: 0, count: count)
        component = Array(repeating: 0, count: count)
        parent = Array(repeating: 0, count: count)
        cursor = Array(repeating: 0, count: count)
        stack = Array(repeating: 0, count: count)
    }

    // One run of edges for each state, in state order, and every number in the graph is a state.
    @Assumption var validConfiguration: Bool {
        count >= 0 && offsets.count == count + 1
            && offsets[0] == 0 && offsets[count] == targets.count
            && (0..<count).allSatisfy { number in
                offsets[number] <= offsets[(number + 1)]
            }
            && (0..<targets.count).allSatisfy { slot in
                targets[slot] >= 1 && targets[slot] <= count
            }
    }

    /// The first state in `from..<to` that no walk has reached, or `to`. Splits the range so the call stack grows only
    /// logarithmically with the number of states, and stops at the first one found.
    func firstUndiscovered(from: Int, to: Int) -> Int {
        let middle = from + (to - from) / 2
        let left = from + 1 < to ? firstUndiscovered(from: from, to: middle) : to
        return from == to ? to : (from + 1 == to ? (index[from - 1] == 0 ? from : to)
            : (left < middle ? left : firstUndiscovered(from: middle, to: to)))
    }

    /// Start a walk at each state no earlier walk has reached, in state order, and walk until the walk returns
    /// from it.
    @Process private static func run() async throws {
        while try await nextRoot() {
            while try await walk() {}
        }
    }

    /// Discovers the first state no walk has reached, after the last root. False when every state is discovered.
    @Step private mutating func nextRoot() -> Bool {
        let next = firstUndiscovered(from: root + 1, to: count + 1)
        if next > count {
            return false
        }
        root = next
        discover(root)
        return true
    }

    /// One move of the walk: read the next edge of `current`, discovering its target if it is new; or, with every
    /// edge read, pop one state of the component `current` finishes, or return to the parent. False when the walk
    /// returns from its root.
    @Step private mutating func walk() -> Bool {
        if cursor[current - 1] < offsets[current] {
            candidate = targets[cursor[current - 1]]
            cursor[current - 1] += 1
            if index[candidate - 1] == 0 {
                discover(candidate)
            } else if component[candidate - 1] == 0 && index[candidate - 1] < lowlink[current - 1] {
                lowlink[current - 1] = index[candidate - 1]
            }
            return true
        }
        if lowlink[current - 1] == index[current - 1] {
            candidate = stack[top - 1]
            component[candidate - 1] = components + 1
            top -= 1
            if candidate != current {
                return true
            }
            components += 1
        }
        // Return to the parent, passing the lowlink up.
        let up = parent[current - 1]
        if up != 0 && lowlink[current - 1] < lowlink[up - 1] {
            lowlink[up - 1] = lowlink[current - 1]
        }
        current = up
        return up != 0
    }

    /// Makes `state` the next discovered state, opens it on the stack and reads its edges next.
    private mutating func discover(_ state: Int) {
        candidate = state
        discovered += 1
        index[state - 1] = discovered
        lowlink[state - 1] = discovered
        top += 1
        stack[top - 1] = state
        parent[state - 1] = current
        cursor[state - 1] = offsets[state - 1]
        current = state
    }

    @Invariant var cursorsStayInRange: Bool {
        index.count == count && lowlink.count == count
            && component.count == count && parent.count == count
            && cursor.count == count && stack.count == count
            && top >= 0 && top <= discovered && discovered <= count
            && components >= 0 && components <= discovered
            && root >= 0 && root <= count
            && current >= 0 && current <= count
            && candidate >= 0 && candidate <= count
            && (0..<count).allSatisfy { number in
                index[number] == 0
                    || (cursor[number] >= offsets[number]
                        && cursor[number] <= offsets[(number + 1)])
            }
    }

    // Each discovered state has its own index, and the indices are one through `discovered`.
    @Invariant var indicesNumberTheDiscoveredStates: Bool {
        (1..<count + 1).filter { number in index[number - 1] > 0 }.count
            == discovered
            && (0..<count).allSatisfy { number in
                index[number] >= 0 && index[number] <= discovered
                    && (index[number] == 0
                        || (0..<count).allSatisfy { other in
                            (other + 1) == (number + 1) || index[other] != index[number]
                        })
            }
    }

    // Every state up to the root is discovered: a walk starts at the first state not discovered.
    @Invariant var statesBeforeTheRootAreDiscovered: Bool {
        (1..<root + 1).allSatisfy { number in index[number - 1] > 0 }
    }

    // The stack holds exactly the open states, each once, in the order of their indices.
    @Invariant var stackHoldsExactlyTheOpenStates: Bool {
        (0..<top).allSatisfy { slot in
            stack[slot] >= 1 && stack[slot] <= count
                && index[stack[slot] - 1] > 0 && component[stack[slot] - 1] == 0
                && ((slot + 1) == top
                    || index[stack[slot] - 1] < index[stack[(slot + 1)] - 1])
        }
        && (0..<count).allSatisfy { number in
            index[number] == 0 || component[number] > 0
                || (0..<top).contains { slot in stack[slot] == (number + 1) }
        }
    }

    // A lowlink is at most the state's own index and is the index of a state of the same component:
    // a state of a finished component names one of that component, and an open state or one being
    // popped names an open state or one being popped.
    @Invariant var lowlinkNamesAStateOfTheSameComponent: Bool {
        (0..<count).allSatisfy { number in
            (index[number] == 0 && lowlink[number] == 0)
                || (lowlink[number] >= 1 && lowlink[number] <= index[number]
                    && (0..<count).contains { other in
                        index[other] == lowlink[number]
                            && (component[other] == component[number]
                                || ((component[other] == 0
                                        || component[other] == components + 1)
                                    && (component[number] == 0
                                        || component[number] == components + 1)))
                    })
        }
    }

    // The search path: `current` is discovered, and each state's parent was discovered before it and has
    // read the edge it was discovered by. Between two searches no state is open.
    @Invariant var searchPathFollowsReadEdges: Bool {
        ((current == 0 && top == 0) || (current > 0 && index[current - 1] > 0))
        && (0..<count).allSatisfy { number in
            parent[number] == 0
                || (index[number] > index[parent[number] - 1]
                    && index[parent[number] - 1] > 0
                    && (offsets[parent[number] - 1]..<cursor[parent[number] - 1]).contains { edge in
                        targets[edge] == (number + 1)
                    })
        }
    }

    // Every edge read leads to a discovered state, and to an open one only if the reading state's
    // lowlink is at most the target's index.
    @Invariant var readEdgesBoundTheLowlink: Bool {
        (0..<count).allSatisfy { number in
            index[number] == 0
                || (offsets[number]..<cursor[number]).allSatisfy { edge in
                    index[targets[edge] - 1] > 0
                        && (component[targets[edge] - 1] > 0
                            || component[number] > 0
                            || lowlink[number] <= index[targets[edge] - 1])
                }
        }
    }

    func isAncestor(_ ancestor: Int, of node: Int) -> Bool {
        node != 0 && (node == ancestor || isAncestor(ancestor, of: parent[node - 1]))
    }

    func isFinishedComponentRoot(_ node: Int) -> Bool {
        component[node - 1] > 0 && component[node - 1] <= components
            && (0..<count).allSatisfy { other in
                component[other] != component[node - 1] || index[other] >= index[node - 1]
            }
    }

    /// Separate finished components follow the forest's depth-first completion order, including disconnected
    /// components that reverse topological order alone does not distinguish. The component discovered first
    /// finishes first unless its root is an ancestor of the other component's root.
    @Invariant var componentsFinishInDepthFirstOrder: Bool {
        (1..<count + 1).allSatisfy { earlier in
            !isFinishedComponentRoot(earlier) || (1..<count + 1).allSatisfy { later in
                !isFinishedComponentRoot(later) || index[earlier - 1] >= index[later - 1]
                    || (component[earlier - 1] > component[later - 1]) == isAncestor(earlier, of: later)
            }
        }
    }

    /// Each discovered tree root is taken in input order. Children of one parent are discovered in the order in
    /// which their first corresponding edge occurs in that parent's adjacency row.
    @Invariant var discoveryFollowsRootAndEdgeOrder: Bool {
        (0..<count).allSatisfy { left in
            index[left] == 0 || (0..<count).allSatisfy { right in
                let earlier = index[right] > 0 && index[left] < index[right]
                let sameParent = parent[left] == parent[right]
                return !earlier || !sameParent || (parent[left] == 0 ? left < right
                    : (offsets[parent[left] - 1]..<offsets[parent[left]]).contains { edge in
                        targets[edge] == left + 1 && (offsets[parent[left] - 1]..<edge).allSatisfy { prior in
                            targets[prior] != right + 1
                        }
                    })
            }
        }
    }

    // Components are numbered from one in the order they finish, and each has a state. States being
    // popped carry the number of the component they finish, one more than `components`.
    @Invariant var componentNumbersAreDense: Bool {
        (0..<count).allSatisfy { number in
            component[number] >= 0 && component[number] <= components + 1
                && (component[number] == 0 || index[number] > 0)
        }
        && (0..<components).allSatisfy { number in
            (0..<count).contains { member in component[member] == (number + 1) }
        }
    }

    // Reverse topological order, and with it maximality: every edge that leaves a finished component
    // leads to a component finished before it. So no state outside a finished component can be
    // reached from it and also reach it.
    @TLAName("edgesLeaveAFinishedComponentOnlyForEarlierOnes") @Invariant var finishedEdgesLeadToEarlierComponents: Bool {
        (0..<count).allSatisfy { number in
            component[number] == 0 || component[number] > components
                || (offsets[number]..<offsets[(number + 1)]).allSatisfy { edge in
                    component[targets[edge] - 1] > 0
                        && component[targets[edge] - 1] <= component[number]
                }
        }
    }

    // A finished component is strongly connected: every nonempty part of it that is not all of it has
    // an edge to the rest of it. Otherwise the part would be closed and its states could not reach
    // the others.
    @Invariant var finishedComponentsAreStronglyConnected: Bool {
        (0..<components).allSatisfy { number in
            Set<Int>.all(subsetsOf: (1..<count + 1).filter { member in
                component[member - 1] == (number + 1)
            }).allSatisfy { part in
                part.isEmpty
                    || part.count == (1..<count + 1).filter { member in
                        component[member - 1] == (number + 1)
                    }.count
                    || part.contains { member in
                        (offsets[member - 1]..<offsets[member]).contains { edge in
                            component[targets[edge] - 1] == (number + 1) && !part.contains(targets[edge])
                        }
                    }
            }
        }
    }

    // When the run ends every state is in a component and the stack is empty.
    @Invariant var finishedRunPutsEveryStateInAComponent: Bool {
        position != .finished || (
            top == 0 && current == 0
                && (0..<count).allSatisfy { number in component[number] > 0 }
        )
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
}

extension StronglyConnectedComponents.Configuration {
    /// States numbered from one: `successors[s - 1]` lists the targets of the edges that leave state `s`,
    /// in the order the search reads them.
    package init(successors: [[Int]]) {
        self.init(count: successors.count,
                  offsets: successors.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(successors.joined()))
    }

    /// A step limit no run reaches. `nextRoot` runs once for each root, at most once for each state, and
    /// once to leave the loop. Each edge is read in one `walk` step, and each state is popped in one and
    /// returned from in at most one more.
    package var stepBound: Int { targets.count + 3 * count + 2 }
}
