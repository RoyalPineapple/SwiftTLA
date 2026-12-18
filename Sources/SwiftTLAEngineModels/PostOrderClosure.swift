import SwiftTLA
import SwiftTLAMacros

/// A depth-first search from roots taken in order: the nodes it reaches in the order it finishes them
/// (post-order), or the first cycle it meets.
///
/// Nodes are numbered from one. The edges that leave node `n` are positions `offsets[n] + 1` through
/// `offsets[n + 1]` of `targets`, read in that order. An edge may repeat and may lead to its own source.
///
/// The search is the recursive one, started from each root in turn that it has not entered yet: entering
/// a node pushes it on the stack and reads its edges in order. An edge to a node not yet entered enters it; an edge to a node already finished is skipped; an
/// edge to a node on the stack closes a cycle, and the search stops. A node whose edges are all read is
/// finished: it is popped and appended to `order`. So every edge of a finished node leads to a node
/// finished before it.
///
/// Output: `preorder` (the nodes in the order they were entered), `order` (post-order), `edges` (the
/// positions in `targets` of the edges read, in the order they were read), `foundBy` (the edge each
/// node was entered by, zero for a root), and `cycle`, which is empty when the search finished every
/// root. With every node as a root, in node order, `order` is an order of all nodes in which each comes
/// after everything it has an edge to. A cycle starts at the node the closing edge leads to, follows the stack, and ends at that
/// node again.
///
/// The statements of a step run in order, and each reads what the ones before it wrote: `scan` names
/// the target `candidate` before it records the edge that entered it.
///
/// It replaces the recursive searches in `FormalModule.swift`. Each line of the module closure search
/// in `ModuleLinker.resolve` maps to a step (`visit` is the recursive function):
///
///     visit(root, path: [root.name])                         -> `nextRoot`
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
/// `TLAModuleBundle.validateDeclaredClosure` is the same search over module names, and the order of
/// variable initializations in `Lowerer` is the search from every variable in declaration
/// order over their dependencies.
@Fair
@TLAModel
package struct PostOrderClosure {
    package enum Location: String, CaseIterable, Sendable {
        case nextRoot, finish, enter, scan, leave, copy
        case done = "Done"
    }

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
    /// The node being entered, or the node a closing edge leads to.
    private(set) package var candidate: Int = 0
    /// The position on the stack copied next into `cycle`.
    private(set) package var copied: Int = 0
    private(set) package var cycle: [Int] = []
    private(set) package var pc: Location = .nextRoot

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
            && (0..<targets.count).allSatisfy { position in
                targets[position] >= 1 && targets[position] <= count
            }
            && (0..<roots.count).allSatisfy { position in
                roots[position] >= 1 && roots[position] <= count
            }
    }

    @Action("nextRoot") mutating func nextRoot() throws {
        try require(pc == .nextRoot)
        if rootsRead < roots.count {
            rootsRead += 1
            if discovered[roots[rootsRead - 1] - 1] == 0 {
                candidate = roots[rootsRead - 1]
                pc = .enter
            }
        } else {
            pc = .finish
        }
    }

    @Action("finish") mutating func finish() throws {
        try require(pc == .finish)
        pc = .done
    }

    @Action("enter") mutating func enter() throws {
        try require(pc == .enter)
        depth += 1
        stack[depth - 1] = candidate
        onStack[candidate - 1] = depth
        preorder.append(candidate)
        discovered[candidate - 1] = preorder.count
        cursor[candidate - 1] = offsets[candidate - 1]
        pc = .scan
    }

    @Action("scan") mutating func scan() throws {
        try require(pc == .scan)
        if cursor[stack[depth - 1] - 1] == offsets[stack[depth - 1]] {
            pc = .leave
        } else if onStack[targets[cursor[stack[depth - 1] - 1]] - 1] > 0 {
            candidate = targets[cursor[stack[depth - 1] - 1]]
            cursor[stack[depth - 1] - 1] += 1
            edges.append(cursor[stack[depth - 1] - 1])
            copied = onStack[candidate - 1]
            pc = .copy
        } else if discovered[targets[cursor[stack[depth - 1] - 1]] - 1] > 0 {
            cursor[stack[depth - 1] - 1] += 1
            edges.append(cursor[stack[depth - 1] - 1])
            pc = .scan
        } else {
            candidate = targets[cursor[stack[depth - 1] - 1]]
            cursor[stack[depth - 1] - 1] += 1
            edges.append(cursor[stack[depth - 1] - 1])
            foundBy[candidate - 1] = cursor[stack[depth - 1] - 1]
            pc = .enter
        }
    }

    @Action("leave") mutating func leave() throws {
        try require(pc == .leave)
        order.append(stack[depth - 1])
        onStack[stack[depth - 1] - 1] = 0
        depth -= 1
        if depth == 0 {
            pc = .nextRoot
        } else {
            pc = .scan
        }
    }

    @Action("copy") mutating func copy() throws {
        try require(pc == .copy)
        if copied <= depth {
            cycle.append(stack[copied - 1])
            copied += 1
            pc = .copy
        } else {
            cycle.append(candidate)
            pc = .finish
        }
    }

    // swiftlint:disable:next identifier_name
    @Action("Terminating") mutating func Terminating() throws {
        try require(pc == .done)
    }

    @Invariant("cursorsStayInRange") var cursorsStayInRange: Bool {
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
    @Invariant("stackIsAPathFromTheRoot") var stackIsAPathFromTheRoot: Bool {
        (depth == 0 || stack[0] == roots[rootsRead - 1])
            && (0..<depth).allSatisfy { position in
                onStack[stack[position] - 1] == (position + 1)
                    && discovered[stack[position] - 1] > 0
            }
            && (2..<(2 < depth + 1 ? depth + 1 : 2)).allSatisfy { position in
                foundBy[stack[position - 1] - 1] > offsets[stack[position - 2] - 1]
                    && foundBy[stack[position - 1] - 1] <= cursor[stack[position - 2] - 1]
                    && targets[foundBy[stack[position - 1] - 1] - 1] == stack[position - 1]
            }
            && (0..<count).allSatisfy { number in
                onStack[number] == 0
                    || (onStack[number] <= depth && stack[onStack[number] - 1] == (number + 1))
            }
    }

    // Each entered node is in the preorder once, at its position. It is a root read so far,
    // entered by no edge, or it was entered by an edge of a node entered before it.
    @Invariant("everyEnteredNodeIsARootOrFoundByAnEdge") var everyEnteredNodeIsARootOrFoundByAnEdge: Bool {
        (0..<preorder.count).allSatisfy { position in
            discovered[preorder[position] - 1] == (position + 1)
                && ((foundBy[preorder[position] - 1] == 0
                        && (0..<rootsRead).contains { root in
                            roots[root] == preorder[position]
                        })
                    || (foundBy[preorder[position] - 1] > 0
                        && targets[foundBy[preorder[position] - 1] - 1] == preorder[position]
                        && (1..<(position + 1)).contains { earlier in
                            foundBy[preorder[position] - 1] > offsets[preorder[earlier - 1] - 1]
                                && foundBy[preorder[position] - 1]
                                    <= offsets[preorder[earlier - 1]]
                        }))
        }
        && (0..<count).allSatisfy { number in
            discovered[number] >= 0 && discovered[number] <= preorder.count
        }
    }

    // The edges read are the first edges of each entered node up to its cursor, each once.
    @Invariant("edgesHoldEachReadEdgeOnce") var edgesHoldEachReadEdgeOnce: Bool {
        (0..<edges.count).allSatisfy { position in
            edges.filter { edge in edge == edges[position] }.count == 1
                && (0..<count).contains { number in
                    discovered[number] > 0 && edges[position] > offsets[number]
                        && edges[position] <= cursor[number]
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
    @Invariant("everyEdgeOfAFinishedNodeLeadsToAnEarlierOne") var finishedEdgesLeadToEarlierNodes: Bool {
        (0..<order.count).allSatisfy { position in
            discovered[order[position] - 1] > 0 && onStack[order[position] - 1] == 0
                && order.filter { number in number == order[position] }.count == 1
                && (offsets[order[position] - 1]..<offsets[order[position]]).allSatisfy { edge in
                    (1..<(position + 1)).contains { earlier in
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
    @Invariant("finishedRunHasAnOrderOrACycle") var finishedRunHasAnOrderOrACycle: Bool {
        pc != .done || (
            cycle.count == 0 && depth == 0 && order.count == preorder.count
                && (0..<roots.count).allSatisfy { position in
                    discovered[roots[position] - 1] > 0
                }
                && (0..<preorder.count).allSatisfy { position in
                    (offsets[preorder[position] - 1]..<offsets[preorder[position]]).allSatisfy { edge in
                        discovered[targets[edge] - 1] > 0
                    }
                })
            || (cycle.count >= 2 && cycle[0] == cycle[cycle.count - 1]
                && (0..<cycle.count).allSatisfy { position in
                    onStack[cycle[position] - 1] > 0
                }
                && (1..<cycle.count).allSatisfy { position in
                    (offsets[cycle[position - 1] - 1]..<offsets[cycle[position - 1]]).contains { edge in
                        targets[edge] == cycle[position]
                    }
                })
    }

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(pc == .done) }
}

extension PostOrderClosure.Configuration {
    /// Nodes numbered from one: `successors[n - 1]` lists the targets of the edges that leave node `n`, in
    /// the order the search reads them.
    package init(successors: [[Int]], roots: [Int]) {
        self.init(count: successors.count,
                  offsets: successors.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(successors.joined()), roots: roots)
    }

    /// A step limit no run reaches. Each root is read once and the last `nextRoot` and the end take three
    /// steps. Each node is entered and left once, and its last `scan` leads to `leave`; each edge is
    /// scanned once; the cycle copies at most one step for each node and one more.
    package var stepBound: Int { roots.count + 4 * count + targets.count + 6 }
}
