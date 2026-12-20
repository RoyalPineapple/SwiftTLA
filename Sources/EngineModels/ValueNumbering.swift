import SwiftTLA
import SwiftTLAMacros

/// Give equivalent expression nodes a shared class number so the compiler can identify repeated expressions.
///
/// ## What the input describes
///
/// Expression outlining works on a directed acyclic graph (DAG). Each node represents an expression and its outgoing edges point to its children. A node may be used by several parent expressions, and several roots can share a child. The graph has no cycles.
///
/// Two nodes belong to the same class if they have the same operation and result type and their ordered children belong to the same classes. For example, two additions with equivalent left and right terms have the same key. Swapping the terms changes their ordered key.
///
/// Nodes have IDs starting at 1. The children of node `n` occupy `offsets[n - 1]..<offsets[n]` in `targets`. A child may repeat. `code[n - 1]` identifies the operation and type. Zero means the expression does not receive a class. A node whose children do not all have classes also receives no class.
///
/// ## How expressions are numbered
///
/// The search starts from each root in order and walks children depth first, in their original order. Each node is processed once. When the walk meets a node it has already visited, it adds a use to that node's class if there is one, without walking its children again.
///
/// After the children have been processed, `number` forms the node's key from its operation code followed by its children's class numbers. The same key receives the same class number. A new key creates a new class. `record` records the resulting class for the node, appends the node to `order`, and increments the count of uses of its class.
///
/// A class also has a cost. A leaf has cost zero. Other classes have cost one plus the costs of their children, capped at four after each addition. `price` walks those child costs one at a time. This gives the compiler a bounded expression cost to use during outlining.
///
/// ## What the checks establish
///
/// The invariants require valid cursors and an open path during traversal. Every numbered node uses the class of its own key, different classes have different keys, and children receive classes first. The recorded costs equal the capped costs of those keys. At completion, every eligible reachable node has a class, the root closure has been visited and every use has been counted. `terminates` checks that the finite DAG traversal eventually ends under the model's fairness assumption.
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
@Fair
@TLAModel
package struct ValueNumbering {
    package enum Location: String, CaseIterable, Sendable {
        case admit, finish, descend, number, price, record
        case done = "Done"
    }

    package let count: Int
    package let code: [Int]
    /// One entry for each node and one more: the number of children of earlier nodes.
    package let offsets: [Int]
    package let targets: [Int]
    package let roots: [Int]

    private(set) package var visited: [Bool]
    /// Each node's class, or zero.
    private(set) package var value: [Int]
    /// The nodes being walked, the last one deepest, and the position in `targets` of the child
    /// each one read last.
    private(set) package var frames: [Int] = []
    private(set) package var cursors: [Int] = []
    /// Roots read so far.
    private(set) package var admitted: Int = 0
    /// The class of each key.
    private(set) package var classes: [[Int]: Int] = [:]
    private(set) package var counts: [Int] = []
    private(set) package var costs: [Int] = []
    /// Numbered nodes in the order they were numbered.
    private(set) package var order: [Int] = []
    /// The node being numbered, its class, and the position in `targets` of the child priced last.
    private(set) package var node: Int = 0
    private(set) package var number: Int = 0
    private(set) package var edge: Int = 0
    private(set) package var pc: Location = .admit

    init(count: Int, code: [Int], offsets: [Int], targets: [Int], roots: [Int]) {
        self.count = count
        self.code = code
        self.offsets = offsets
        self.targets = targets
        self.roots = roots
        visited = Array(repeating: false, count: count)
        value = Array(repeating: 0, count: count)
    }

    // One run of children for each node, in node order, and every number in the graph is a node.
    // Expression trees have no cycle. On a cycle the walk still ends: a node on it is still open
    // when the walk meets it again, so no node on the cycle gets a class.
    @Assumption var validConfiguration: Bool {
        count >= 0 && code.count == count && offsets.count == count + 1
            && offsets[0] == 0 && offsets[count] == targets.count
            && (0..<count).allSatisfy { node in
                offsets[node] <= offsets[(node + 1)] && code[node] >= 0
            }
            && (0..<targets.count).allSatisfy { position in
                targets[position] >= 1 && targets[position] <= count
            }
            && (0..<roots.count).allSatisfy { position in
                roots[position] >= 1 && roots[position] <= count
            }
    }

    /// The node whose children include position `position` of `targets`, searching from node `from` on.
    func owner(of position: Int, from: Int) -> Int {
        offsets[from] > position ? from : owner(of: position, from: from + 1)
    }

    /// The cost of numbered node `member` after pricing its children up to position `through` of `targets`: one,
    /// then each child's class cost added, capped at four after each child.
    func priced(_ member: Int, through: Int) -> Int {
        let before = through == offsets[member - 1] ? 1 : priced(member, through: through - 1)
        let sum = through == offsets[member - 1] ? 1 : before + costs[value[targets[through - 1] - 1] - 1]
        return sum < 4 ? sum : 4
    }

    @Action mutating func admit() throws {
        try #when(pc == .admit)
        if admitted < roots.count {
            admitted += 1
            if visited[roots[admitted - 1] - 1] {
                if value[roots[admitted - 1] - 1] > 0 {
                    counts[value[roots[admitted - 1] - 1] - 1] += 1
                }
            } else {
                visited[roots[admitted - 1] - 1] = true
                frames.append(roots[admitted - 1])
                cursors.append(offsets[roots[admitted - 1] - 1])
                pc = .descend
            }
        } else {
            pc = .finish
        }
    }

    @Action mutating func finish() throws {
        try #when(pc == .finish)
        pc = .done
    }

    @Action mutating func descend() throws {
        try #when(pc == .descend)
        if frames.count == 0 {
            pc = .admit
        } else if cursors[cursors.count - 1] == offsets[frames[frames.count - 1]] {
            node = frames[frames.count - 1]
            frames.remove(at: frames.count - 1)
            cursors.remove(at: cursors.count - 1)
            pc = .number
        } else if visited[targets[cursors[cursors.count - 1]] - 1] {
            if value[targets[cursors[cursors.count - 1]] - 1] > 0 {
                counts[value[targets[cursors[cursors.count - 1]] - 1] - 1] += 1
            }
            cursors[cursors.count - 1] += 1
            pc = .descend
        } else {
            let child = targets[cursors[cursors.count - 1]]
            visited[child - 1] = true
            frames.append(child)
            cursors = Array(cursors.dropLast()) + [cursors[cursors.count - 1] + 1, offsets[child - 1]]
            pc = .descend
        }
    }

    @TLAName("number") @Action mutating func numberNode() throws {
        try #when(pc == .number)
        if code[node - 1] == 0
            || !(offsets[node - 1]..<offsets[node])
                .allSatisfy({ position in value[targets[position] - 1] > 0 }) {
            pc = .descend
        } else {
            let key = [code[node - 1]] + (offsets[node - 1]..<offsets[node]).map { position in
                value[targets[position] - 1]
            }
            if classes.keys.contains(key) {
                number = classes[key, default: 0]
                pc = .record
            } else {
                number = counts.count + 1
                classes.updateValue(number, forKey: key)
                counts.append(0)
                costs.append(offsets[node - 1] == offsets[node] ? 0 : 1)
                edge = offsets[node - 1]
                pc = .price
            }
        }
    }

    @Action mutating func price() throws {
        try #when(pc == .price)
        if edge == offsets[node] {
            pc = .record
        } else {
            edge += 1
            let cost = costs[number - 1] + costs[value[targets[edge - 1] - 1] - 1]
            costs[number - 1] = cost < 4 ? cost : 4
            pc = .price
        }
    }

    @Action mutating func record() throws {
        try #when(pc == .record)
        value[node - 1] = number
        counts[number - 1] += 1
        order.append(node)
        pc = .descend
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(pc == .done)
    }

    @Invariant var cursorsStayInRange: Bool {
        visited.count == count && value.count == count
            && frames.count == cursors.count && frames.count <= count
            && admitted >= 0 && admitted <= roots.count
            && counts.count == costs.count && counts.count <= count
            && order.count <= count
            && (0..<frames.count).allSatisfy { depth in
                cursors[depth] >= offsets[frames[depth] - 1]
                    && cursors[depth] <= offsets[frames[depth]]
            }
    }

    // The walk holds a path: each frame is a visited, unnumbered child of the frame before, the one
    // its cursor read last, and no node is on the path twice.
    @Invariant var walkIsAPathOfOpenNodes: Bool {
        (0..<frames.count).allSatisfy { depth in
            visited[frames[depth] - 1] && value[frames[depth] - 1] == 0
                && !order.contains(frames[depth])
                && ((depth + 1) == 1 || targets[cursors[depth - 1] - 1] == frames[depth])
                && ((depth + 1)..<frames.count).allSatisfy { deeper in
                    frames[deeper] != frames[depth]
                }
        }
    }

    // Each numbered node is in `order` once, has a code, and has the class of its key; every
    // class has a numbered node, and two classes have different keys.
    @Invariant var classesAreTheKeysOfNumberedNodes: Bool {
        (0..<order.count).allSatisfy { position in
            let member = order[position]
            return visited[member - 1] && code[member - 1] > 0
                && value[member - 1] >= 1 && value[member - 1] <= counts.count
                && order.filter { other in other == member }.count == 1
                && classes[[code[member - 1]] + (offsets[member - 1]..<offsets[member]).map { edge in
                    value[targets[edge] - 1]
                }, default: 0] == value[member - 1]
        }
        && (0..<count).allSatisfy { node in
            value[node] == 0 || order.contains((node + 1))
        }
        && classes.keys.count == counts.count
        && classes.keys.allSatisfy { key in
            classes[key, default: 0] >= 1 && classes[key, default: 0] <= counts.count
        }
    }

    // The table is a bijection between keys and their class numbers. At completion each class has a representative.
    @Invariant var classesHaveDistinctKeys: Bool {
        classes.keys.allSatisfy { key in
            classes.keys.filter { other in classes[other, default: 0] == classes[key, default: 0] }.count == 1
        }
        && (pc != .done || (1..<counts.count + 1).allSatisfy { number in value.contains(number) })
    }

    // A node is numbered only after its children: every child of a numbered node has a class
    // that was there before the node's own.
    @Invariant var childrenAreNumberedFirst: Bool {
        (0..<order.count).allSatisfy { position in
            (offsets[order[position] - 1]..<offsets[order[position]]).allSatisfy { edge in
                (1..<(position + 1)).contains { earlier in
                    order[earlier - 1] == targets[edge]
                }
            }
        }
    }

    // A class's cost is zero without children, and otherwise at least one and at most four.
    @Invariant var costsAreCapped: Bool {
        (0..<costs.count).allSatisfy { number in
            costs[number] >= 0 && costs[number] <= 4
        }
    }

    // When the run ends, every node under a root is visited, and a node with a code whose
    // children all have classes has a class itself.
    @Invariant var finishedRunNumbersEveryEligibleNode: Bool {
        pc != .done || (
            frames.count == 0
                && (0..<roots.count).allSatisfy { position in
                    visited[roots[position] - 1]
                }
                && (0..<count).allSatisfy { node in
                    !visited[node] || (
                        (offsets[node]..<offsets[(node + 1)])
                            .allSatisfy { edge in visited[targets[edge] - 1] }
                        && ((value[node] > 0)
                            == (code[node] > 0
                                && (offsets[node]..<offsets[(node + 1)])
                                    .allSatisfy { edge in value[targets[edge] - 1] > 0 })))
                }
        )
    }

    // A class's cost is the cost of its key: zero without children, else one plus each child's cost, capped at
    // four after each child. Every numbered node of a class has the same key, so any one of them gives it.
    @Invariant var costsAreTheCostsOfTheKeys: Bool {
        (0..<order.count).allSatisfy { position in
            let member = order[position]
            let expected = offsets[member - 1] == offsets[member] ? 0 : priced(member, through: offsets[member])
            return costs[value[member - 1] - 1] == expected
        }
    }

    // When the run ends, a class's use count is the number of times the walk met one of its nodes: each time a
    // root names it, and each time a visited node has it as a child. A node met while still open gets no class, so
    // no meeting is lost.
    @Invariant var finishedRunCountsEveryUse: Bool {
        pc != .done || (1..<counts.count + 1).allSatisfy { number in
            let fromRoots = (0..<roots.count).filter { position in value[roots[position] - 1] == number }.count
            let fromChildren = (0..<targets.count).filter { position in
                visited[owner(of: position, from: 1) - 1] && value[targets[position] - 1] == number
            }.count
            return counts[number - 1] == fromRoots + fromChildren
        }
    }

    /// Repeatedly adds every child of a reached node. At most `count` rounds reach every descendant.
    func reachableClosure(_ reached: Set<Int>, remaining: Int) -> Set<Int> {
        let expanded = Set((1..<count + 1).filter { child in
            reached.contains(child) || (1..<count + 1).contains { parent in
                reached.contains(parent) && (offsets[parent - 1]..<offsets[parent]).contains { edge in targets[edge] == child }
            }
        })
        return remaining == 0 || expanded == reached ? reached : reachableClosure(expanded, remaining: remaining - 1)
    }

    func visitsExactlyTheRootClosure() -> Bool {
        let reached = reachableClosure(Set(roots), remaining: count)
        return (0..<count).allSatisfy { index in visited[index] == reached.contains(index + 1) }
    }

    @Invariant var finishedVisitsExactlyTheRootClosure: Bool {
        pc != .done || visitsExactlyTheRootClosure()
    }

    @Temporal var terminates: TemporalProperty { .eventually(pc == .done) }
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
