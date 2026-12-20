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
/// - `nextRoot` selects the next undiscovered state in number order. `discover` assigns it a new discovery `index`, copies that number into `lowlink`, pushes the state on the stack and makes it `current`. A discovery index of zero means unvisited.
/// - `scan` examines the next edge of `current`. If its target is new, the search descends to it. If the target is still open, its discovery index can lower the current lowlink.
/// - The lowlink summarizes the earliest indexed open state reached by the explored part of the search. If every edge of `current` has been read and its lowlink equals its own discovery index, the state is the root of a finished component.
/// - `pop` removes states from the open stack through that root, assigning all of them the next component number.
/// - `return` passes the child's lowlink to its parent, lowering the parent's value if needed, and resumes the parent's suspended search. With no parent the search returns to `nextRoot`.
///
/// The model replaces recursive calls with the parent chain and records each state's edge position in `cursor`. Its stack has `count` entries and `top` identifies how many are in use. A push or pop can update the existing array buffer in the generated machine.
///
/// The invariants check discovery numbering and edge order, exact stack membership, search paths, and how scanned edges bound lowlinks. They check that finished components are strongly connected and numbered densely in finishing order. A finished run assigns every state. `terminates` checks that this finite search ends under the model's fairness assumption.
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
@Fair
@TLAModel
package struct StronglyConnectedComponents {
    package enum Location: String, CaseIterable, Sendable {
        case nextRoot, finish, discover, scan, pop, leave
        case done = "Done"
    }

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
    /// The last state considered as a root of the search. Every state before it is discovered.
    private(set) package var root: Int = 0
    /// The state whose edges are being read, zero between two searches.
    private(set) package var current: Int = 0
    /// The state about to be discovered, the target of the edge read last, or the state popped last.
    private(set) package var candidate: Int = 0
    private(set) package var pc: Location = .nextRoot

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
            && (0..<targets.count).allSatisfy { position in
                targets[position] >= 1 && targets[position] <= count
            }
    }

    @Action mutating func nextRoot() throws {
        try #when(pc == .nextRoot)
        if root < count {
            root += 1
            if index[root - 1] == 0 {
                candidate = root
                pc = .discover
            }
        } else {
            pc = .finish
        }
    }

    @Action mutating func finish() throws {
        try #when(pc == .finish)
        pc = .done
    }

    @Action mutating func discover() throws {
        try #when(pc == .discover)
        discovered += 1
        index[candidate - 1] = discovered
        lowlink[candidate - 1] = discovered
        top += 1
        stack[top - 1] = candidate
        parent[candidate - 1] = current
        cursor[candidate - 1] = offsets[candidate - 1]
        current = candidate
        pc = .scan
    }

    @Action mutating func scan() throws {
        try #when(pc == .scan)
        if cursor[current - 1] == offsets[current] {
            if lowlink[current - 1] == index[current - 1] {
                pc = .pop
            } else {
                pc = .leave
            }
        } else {
            candidate = targets[cursor[current - 1]]
            if index[candidate - 1] == 0 {
                cursor[current - 1] += 1
                pc = .discover
            } else if component[candidate - 1] == 0
                     && index[candidate - 1] < lowlink[current - 1] {
                cursor[current - 1] += 1
                lowlink[current - 1] = index[candidate - 1]
                pc = .scan
            } else {
                cursor[current - 1] += 1
                pc = .scan
            }
        }
    }

    @Action mutating func pop() throws {
        try #when(pc == .pop)
        candidate = stack[top - 1]
        if candidate == current {
            component[candidate - 1] = components + 1
            top -= 1
            components += 1
            pc = .leave
        } else {
            component[candidate - 1] = components + 1
            top -= 1
            pc = .pop
        }
    }

    @Action mutating func leave() throws {
        try #when(pc == .leave)
        if parent[current - 1] == 0 {
            current = 0
            pc = .nextRoot
        } else if lowlink[current - 1] < lowlink[parent[current - 1] - 1] {
            // The parent's lowlink is written while `current` still names the child.
            lowlink[parent[current - 1] - 1] = lowlink[current - 1]
            current = parent[current - 1]
            pc = .scan
        } else {
            current = parent[current - 1]
            pc = .scan
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(pc == .done)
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

    // Every state before the root is discovered: a search starts at the first state not discovered.
    @Invariant var statesBeforeTheRootAreDiscovered: Bool {
        (1..<(1 < root ? root : 1)).allSatisfy { number in index[number - 1] > 0 }
    }

    // The stack holds exactly the open states, each once, in the order of their indices.
    @Invariant var stackHoldsExactlyTheOpenStates: Bool {
        (0..<top).allSatisfy { position in
            stack[position] >= 1 && stack[position] <= count
                && index[stack[position] - 1] > 0 && component[stack[position] - 1] == 0
                && ((position + 1) == top
                    || index[stack[position] - 1] < index[stack[(position + 1)] - 1])
        }
        && (0..<count).allSatisfy { number in
            index[number] == 0 || component[number] > 0
                || (0..<top).contains { position in stack[position] == (number + 1) }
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

    // Every edge read leads to a discovered state, except the one just read to a state about to be
    // discovered, and to an open one only if the reading state's
    // lowlink is at most the target's index.
    @Invariant var readEdgesBoundTheLowlink: Bool {
        (0..<count).allSatisfy { number in
            index[number] == 0
                || (offsets[number]..<cursor[number]).allSatisfy { edge in
                    (index[targets[edge] - 1] == 0 && targets[edge] == candidate
                        && (number + 1) == current && (edge + 1) == cursor[number])
                    || (index[targets[edge] - 1] > 0
                        && (component[targets[edge] - 1] > 0
                            || component[number] > 0
                            || lowlink[number] <= index[targets[edge] - 1]))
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
        pc != .done || (
            top == 0 && current == 0
                && (0..<count).allSatisfy { number in component[number] > 0 }
        )
    }

    @Temporal var terminates: TemporalProperty { .eventually(pc == .done) }
}

extension StronglyConnectedComponents.Configuration {
    /// States numbered from one: `successors[s - 1]` lists the targets of the edges that leave state `s`,
    /// in the order the search reads them.
    package init(successors: [[Int]]) {
        self.init(count: successors.count,
                  offsets: successors.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(successors.joined()))
    }

    /// A step limit no run reaches. `nextRoot` runs once for each state and once to leave the loop. Each
    /// state is discovered once, finishes its scan once, is popped once and is left once; each edge is
    /// read once.
    package var stepBound: Int { targets.count + 6 * count + 4 }
}
