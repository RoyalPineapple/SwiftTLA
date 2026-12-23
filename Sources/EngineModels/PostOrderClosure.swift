import SwiftTLA
import SwiftTLAMacros

/// Visit all nodes reachable from an ordered list of roots. Return the order in which the search finishes the nodes, or the first cycle it encounters.
///
/// ## Where the algorithm is used
///
/// When a module imports another module, the linker must discover that module and its own imports. An import cycle prevents a dependency-first order. For example, if A imports B and B imports C, with no cycle, the linker should finish C before B and B before A. The same kind of search also works for dependencies between variables.
///
/// The caller supplies numbered nodes and ordered roots. A node ID starts at 1. Its outgoing edges occupy `offsets[n - 1]..<offsets[n]` in the Swift array `targets`. An edge may repeat and may lead back to its source.
///
/// ## How depth-first search works
///
/// The model explores one branch to its end before moving on to the next branch, as a recursive Swift function would. It keeps an explicit stack instead of calling itself recursively. The search starts from each root in order, skipping a root it has already entered.
///
/// - Entering a node pushes it onto the stack and starts reading its edges in order.
/// - An edge to a new node enters that node and suspends the current node's scan.
/// - An edge to a finished node is skipped. Its dependencies have already been visited.
/// - An edge to a node still on the stack closes a cycle. The model records the part of the stack from that destination to the current node, plus the destination again, then stops.
/// - When all edges of a node have been read, the node is popped and appended to `order`. This is post-order, the order in which nodes finish.
///
/// Each `walk` step makes one of these moves. Within a step, statements run sequentially. For instance, `walk` identifies `candidate` before recording the edge that entered it. A walk that stops at a closing edge leaves the cycle on the stack, so `stoppedAtCycle` tells the two endings apart and `copy` copies the cycle out.
///
/// ## Result and checks
///
/// `preorder` is the order in which the nodes were entered. `order` is their finishing order. `edges` contains the IDs of edges read, including repeated edges, in reading order. An edge ID is its position in `targets` starting at 1. `foundBy` stores the edge ID that first entered each node, or zero for a root. `cycle` is empty after successful closure of every root. With every node supplied as a root, a successful `order` contains every node after all nodes it has edges to.
///
/// The invariants check that the stack is a path, that every discovered node came from a root or a recorded edge, and that edges are read once and in row order. Completion requires an order for the root closure or a cycle, and the cycle must be the closing edge and corresponding suffix of the stack. `terminates` checks that the traversal ends: the process is weakly fair, and each `walk` enters a root or a node, reads an edge, or finishes a node, each at most once.
///
/// It replaces the recursive searches in `FormalModule.swift`. Each line of the module closure search
/// in `ModuleLinker.resolve` maps to a step (`visit` is the recursive function):
///
///     visit(root, path: [root.name])                         -> `walk` on an empty stack calls `enter`
///     sourceByName[module.name] = source                     -> `enter`: `discovered`, `preorder`
///     active.append(module.name)                             -> `enter`: the stack
///     for imported in module.imports { edges.append(...)     -> `walk`, one edge a step; `edges`
///         try visit(imported, path: edgePath)                -> `walk` calls `enter`; `foundBy` keeps the path
///     if let previousSource = sourceByName[module.name] { return }  -> `walk` skips a discovered node
///     if let cycleStart = active.firstIndex(of: module.name) -> `walk` stops at a node on the stack
///         Array(active[cycleStart...]) + [module.name]       -> `stoppedAtCycle`, then `copy`
///     defer { active.removeLast() }                          -> `walk` with every edge read
///     entries.append(Entry(...))                             -> `walk` with every edge read: `order`
///
/// `TLAModuleBundle.validateDeclaredClosure` is the same search over module names, and the order of
/// variable initializations in `Lowerer` is the search from every variable in declaration
/// order over their dependencies.
@TLAModel
package struct PostOrderClosure {
    package let count: Int
    /// One entry for each node and one more: the number of edges that leave earlier nodes.
    package let offsets: [Int]
    package let targets: [Int]
    package let roots: [Int]

    /// The position of each node in `preorder`, or zero for a node not entered.
    private(set) package var discovered: [Int]
    /// The position of each node on the stack, or zero for a node not on it.
    private(set) package var onStack: [Int]
    /// The position in `targets` of the edge each node read last.
    private(set) package var cursor: [Int]
    /// The position in `targets` of the edge each node was entered by; zero for the root.
    private(set) package var foundBy: [Int]
    /// The nodes entered and not finished: positions 1 through `depth`.
    private(set) package var stack: [Int]
    private(set) package var depth: Int = 0
    private(set) package var preorder: [Int] = []
    private(set) package var order: [Int] = []
    private(set) package var edges: [Int] = []
    /// Roots read so far. The one read last is `roots[rootsRead]`.
    private(set) package var rootsRead: Int = 0
    /// The root entered last or the target of the edge read last; after a stop, the node the closing edge
    /// leads to.
    private(set) package var candidate: Int = 0
    /// The position on the stack copied next into `cycle`; zero unless the walk stopped at a cycle.
    private(set) package var copied: Int = 0
    private(set) package var cycle: [Int] = []

    init(count: Int, offsets: [Int], targets: [Int], roots: [Int]) {
        self.count = count
        self.offsets = offsets
        self.targets = targets
        self.roots = roots
        discovered = Array(repeating: 0, count: count)
        onStack = Array(repeating: 0, count: count)
        cursor = Array(repeating: 0, count: count)
        foundBy = Array(repeating: 0, count: count)
        stack = Array(repeating: 0, count: count)
    }

    // One run of edges for each node, in node order; every number in the graph is a node.
    @Assumption var validConfiguration: Bool {
        count >= 0 && offsets.count == count + 1
            && offsets[0] == 0 && offsets[count] == targets.count
            && (0..<count).allSatisfy { number in
                offsets[number] <= offsets[(number + 1)]
            }
            && (0..<targets.count).allSatisfy { slot in
                targets[slot] >= 1 && targets[slot] <= count
            }
            && (0..<roots.count).allSatisfy { slot in
                roots[slot] >= 1 && roots[slot] <= count
            }
    }

    /// The first position in `from..<to` of `roots` whose root is not entered yet, or `to`. Splits the range so the
    /// call stack grows only logarithmically with the number of roots, and stops at the first one found.
    func firstUnenteredRoot(from: Int, to: Int) -> Int {
        let middle = from + (to - from) / 2
        let left = from + 1 < to ? firstUnenteredRoot(from: from, to: middle) : to
        return from == to ? to : (from + 1 == to ? (discovered[roots[from] - 1] == 0 ? from : to)
            : (left < middle ? left : firstUnenteredRoot(from: middle, to: to)))
    }

    /// Walks depth first from each root in order until an edge closes a cycle, then copies the cycle, if any.
    @Process private static func run() async throws {
        while try await walk() {}
        if try await stoppedAtCycle() {
            while try await copy() {}
        }
    }

    /// One move of the search. With the stack empty, it enters the next root not entered yet. Otherwise it
    /// reads the next edge of the node on top and enters its target if that is new, or, with every edge read,
    /// finishes the node on top. False when every root is searched, or at an edge to a node on the stack:
    /// that edge closes a cycle.
    @Step private mutating func walk() -> Bool {
        if depth == 0 {
            rootsRead = firstUnenteredRoot(from: rootsRead, to: roots.count)
            if rootsRead == roots.count {
                return false
            }
            rootsRead += 1
            candidate = roots[rootsRead - 1]
            enter()
            return true
        }
        let top = stack[depth - 1]
        if cursor[top - 1] == offsets[top] {
            order.append(top)
            onStack[top - 1] = 0
            depth -= 1
            return true
        }
        candidate = targets[cursor[top - 1]]
        cursor[top - 1] += 1
        edges.append(cursor[top - 1])
        if onStack[candidate - 1] > 0 {
            return false
        }
        if discovered[candidate - 1] == 0 {
            foundBy[candidate - 1] = cursor[top - 1]
            enter()
        }
        return true
    }

    /// Pushes `candidate` and starts reading its edges.
    private mutating func enter() {
        depth += 1
        stack[depth - 1] = candidate
        onStack[candidate - 1] = depth
        preorder.append(candidate)
        discovered[candidate - 1] = preorder.count
        cursor[candidate - 1] = offsets[candidate - 1]
    }

    /// Whether the walk stopped at an edge that closes a cycle, which leaves its nodes on the stack. The copy
    /// then starts where the edge's target is on the stack.
    @Step private mutating func stoppedAtCycle() -> Bool {
        if depth == 0 {
            return false
        }
        copied = onStack[candidate - 1]
        return true
    }

    /// Copies the next node of the stack into `cycle`, then closes it with the candidate.
    @Step private mutating func copy() -> Bool {
        if copied <= depth {
            cycle.append(stack[copied - 1])
            copied += 1
            return true
        }
        cycle.append(candidate)
        return false
    }

    @Invariant var cursorsStayInRange: Bool {
        discovered.count == count && onStack.count == count
            && cursor.count == count && foundBy.count == count
            && stack.count == count
            && rootsRead >= 0 && rootsRead <= roots.count
            && depth >= 0 && depth <= count
            && preorder.count <= count && order.count <= preorder.count
            && edges.count <= targets.count && cycle.count <= count + 1
            && (0..<count).allSatisfy { number in
                discovered[number] == 0
                    || (cursor[number] >= offsets[number]
                        && cursor[number] <= offsets[(number + 1)])
            }
    }

    // The stack is a path of edges from the root read last, each node on it once, at its position.
    @Invariant var stackIsAPathFromTheRoot: Bool {
        (depth == 0 || stack[0] == roots[rootsRead - 1])
            && (0..<depth).allSatisfy { slot in
                onStack[stack[slot] - 1] == (slot + 1)
                    && discovered[stack[slot] - 1] > 0
            }
            && (2..<(2 < depth + 1 ? depth + 1 : 2)).allSatisfy { slot in
                foundBy[stack[slot - 1] - 1] > offsets[stack[slot - 2] - 1]
                    && foundBy[stack[slot - 1] - 1] <= cursor[stack[slot - 2] - 1]
                    && targets[foundBy[stack[slot - 1] - 1] - 1] == stack[slot - 1]
            }
            && (0..<count).allSatisfy { number in
                onStack[number] == 0
                    || (onStack[number] <= depth && stack[onStack[number] - 1] == (number + 1))
            }
    }

    // Each entered node is in the preorder once, at its position. It is a root read so far,
    // entered by no edge, or it was entered by an edge of a node entered before it.
    @Invariant var everyEnteredNodeIsARootOrFoundByAnEdge: Bool {
        (0..<preorder.count).allSatisfy { slot in
            discovered[preorder[slot] - 1] == (slot + 1)
                && ((foundBy[preorder[slot] - 1] == 0
                        && (0..<rootsRead).contains { root in
                            roots[root] == preorder[slot]
                        })
                    || (foundBy[preorder[slot] - 1] > 0
                        && targets[foundBy[preorder[slot] - 1] - 1] == preorder[slot]
                        && (1..<(slot + 1)).contains { earlier in
                            foundBy[preorder[slot] - 1] > offsets[preorder[earlier - 1] - 1]
                                && foundBy[preorder[slot] - 1]
                                    <= offsets[preorder[earlier - 1]]
                        }))
        }
        && (0..<count).allSatisfy { number in
            discovered[number] >= 0 && discovered[number] <= preorder.count
                && (discovered[number] == 0 || preorder[discovered[number] - 1] == number + 1)
        }
    }

    // The edges read are the first edges of each entered node up to its cursor, each once.
    @Invariant var edgesHoldEachReadEdgeOnce: Bool {
        (0..<edges.count).allSatisfy { slot in
            edges.filter { edge in edge == edges[slot] }.count == 1
                && (0..<count).contains { number in
                    discovered[number] > 0 && edges[slot] > offsets[number]
                        && edges[slot] <= cursor[number]
                }
        }
        && (0..<count).allSatisfy { number in
            discovered[number] == 0
                || (offsets[number]..<cursor[number]).allSatisfy { edge in
                    edges.contains((edge + 1))
                }
        }
    }

    // Post-order: each finished node is in the order once, off the stack, and every edge it
    // has leads to a node finished before it. Every entered node off the stack is finished.
    @TLAName("everyEdgeOfAFinishedNodeLeadsToAnEarlierOne") @Invariant var finishedEdgesLeadToEarlierNodes: Bool {
        (0..<order.count).allSatisfy { slot in
            discovered[order[slot] - 1] > 0 && onStack[order[slot] - 1] == 0
                && order.filter { number in number == order[slot] }.count == 1
                && (offsets[order[slot] - 1]..<offsets[order[slot]]).allSatisfy { edge in
                    (1..<(slot + 1)).contains { earlier in
                        order[earlier - 1] == targets[edge]
                    }
                }
        }
        && (0..<count).allSatisfy { number in
            discovered[number] == 0 || onStack[number] > 0 || order.contains((number + 1))
        }
    }

    // A finished run entered every root and finished every node it entered, and they are closed
    // under edges: the nodes reachable from the roots. Or it found a cycle of nodes on the stack: it starts and
    // ends at the same node, and each next node is a target of an edge of the one before.
    @Invariant var finishedRunHasAnOrderOrACycle: Bool {
        position != .finished || (
            cycle.count == 0 && depth == 0 && order.count == preorder.count
                && (0..<roots.count).allSatisfy { slot in
                    discovered[roots[slot] - 1] > 0
                }
                && (0..<preorder.count).allSatisfy { slot in
                    (offsets[preorder[slot] - 1]..<offsets[preorder[slot]]).allSatisfy { edge in
                        discovered[targets[edge] - 1] > 0
                    }
                })
            || (cycle.count >= 2 && cycle[0] == cycle[cycle.count - 1]
                && (0..<cycle.count).allSatisfy { slot in
                    onStack[cycle[slot] - 1] > 0
                }
                && (1..<cycle.count).allSatisfy { slot in
                    (offsets[cycle[slot - 1] - 1]..<offsets[cycle[slot - 1]]).contains { edge in
                        targets[edge] == cycle[slot]
                    }
                })
    }

    @Invariant var edgesFromEachNodeAreReadInOrder: Bool {
        (0..<edges.count).allSatisfy { slot in
            (0..<count).allSatisfy { number in
                edges[slot] <= offsets[number] + 1 || edges[slot] > offsets[number + 1]
                    || (0..<slot).contains { previous in edges[previous] == edges[slot] - 1 }
            }
        }
    }

    @Invariant var cycleIsClosingEdgeAndStackSuffix: Bool {
        position != .finished || cycle.isEmpty || (depth > 0 && candidate >= 1 && candidate <= count
            && onStack[candidate - 1] > 0 && cycle.count == depth - onStack[candidate - 1] + 2
            && cycle[cycle.count - 1] == candidate
            && (0..<cycle.count - 1).allSatisfy { slot in
                cycle[slot] == stack[onStack[candidate - 1] + slot - 1]
            }
            && edges.count > 0 && edges[edges.count - 1] == cursor[stack[depth - 1] - 1]
            && targets[edges[edges.count - 1] - 1] == candidate)
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
}

extension PostOrderClosure.Configuration {
    /// Nodes numbered from one: `successors[n - 1]` lists the targets of the edges that leave node `n`, in
    /// the order the search reads them.
    package init(successors: [[Int]], roots: [Int]) {
        self.init(count: successors.count,
                  offsets: successors.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(successors.joined()), roots: roots)
    }

    /// A step limit no run reaches. `walk` enters each node at most once, as a root or through an edge,
    /// reads each edge at most once and finishes each node at most once, and one more `walk` ends the
    /// search. `stoppedAtCycle` takes one step, and `copy` one for each node on the stack and one to close
    /// the cycle.
    package var stepBound: Int { 3 * count + targets.count + 4 }
}
