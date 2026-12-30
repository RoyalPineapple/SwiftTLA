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
/// `nextRoot` reads the roots in order, and `startWalk` starts a walk at each one not visited yet. `descend` walks children depth first, in their original order. Each node is processed once. When the walk meets a node it has already visited, it adds a use to that node's class if there is one, without walking its children again.
///
/// Once every child of the deepest node has been read, `leave` takes it off the walk and `numberNode` forms its key from its operation code followed by its children's class numbers. The same key receives the same class number. A new key creates a new class. `record` records the resulting class for the node, appends the node to `order`, and increments the count of uses of its class.
///
/// A class also has a cost. A leaf has cost zero. Other classes have cost one plus the costs of their children, capped at four after each addition. `price` adds those child costs one at a time. This gives the compiler a bounded expression cost to use during outlining.
///
/// ## What the checks establish
///
/// The invariants require valid cursors and an open path during traversal. Every numbered node uses the class of its own key, different classes have different keys, and children receive classes first. The recorded costs equal the capped costs of those keys. At completion, every eligible reachable node has a class, the root closure has been visited and every use has been counted. `terminates` checks that the traversal ends: the process is weakly fair, and every loop reads a root, a child position or a node at most once.
///
/// It replaces the first loop of the hand-written `ExpressionOutlining` initializer, whose nodes are
/// the distinct expression trees under the roots. Each line of that code maps to a step:
///
///     var pending = roots.reversed().map { ($0, false) }        -> `nextRoot`, one root a step
///     if !visited.insert(node).inserted {
///         if let number = values[node] { counts[number] += 1 }  -> `startWalk` and `descend`
///     pending.append(contentsOf: node.children ...)             -> `descend`, one child a step
///     let (node, expanded) = pending.removeLast()               -> `leave`, once `descend` read every child
///     guard node.resultType == ..., switch node.operation       -> the caller's `code`, zero to skip
///     let children = node.children.compactMap { values[$0] }    -> `numberNode` tests every child
///     if let existing = numbers[key] ... else { number = groups.count ... } -> `numberNode`
///     costs.append(children.reduce(...) { min(4, $0 + costs[$1]) })         -> `price`, one child a step
///     values[node] = number; groups[number].append(node); counts[number] += 1 -> `record`, in the
///                                                     step that finds the class or prices its last child
@TLAModel
package struct ValueNumbering {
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
            && (0..<targets.count).allSatisfy { child in
                targets[child] >= 1 && targets[child] <= count
            }
            && (0..<roots.count).allSatisfy { root in
                roots[root] >= 1 && roots[root] <= count
            }
    }

    /// The node whose children include position `child` of `targets`, searching from node `from` on.
    func owner(of child: Int, from: Int) -> Int {
        offsets[from] > child ? from : owner(of: child, from: from + 1)
    }

    /// The cost of numbered node `member` after pricing its children up to position `through` of `targets`: one,
    /// then each child's class cost added, capped at four after each child.
    func priced(_ member: Int, through: Int) -> Int {
        let before = through == offsets[member - 1] ? 1 : priced(member, through: through - 1)
        let sum = through == offsets[member - 1] ? 1 : before + costs[value[targets[through - 1] - 1] - 1]
        return sum < 4 ? sum : 4
    }

    /// Walks from each root in order and numbers each node after its children.
    @Process private static func run() async throws {
        while try await nextRoot() {
            if try await startWalk() {
                while try await finishNext() {
                    if try await numberNode() {
                        while try await price() {}
                    }
                }
            }
        }
    }

    /// Reads the next root. False when every root is read.
    @Step private mutating func nextRoot() -> Bool {
        if admitted == roots.count {
            return false
        }
        admitted += 1
        return true
    }

    /// Starts the walk at the root read last. A root visited before starts none: it counts a use of its class, if
    /// it has one, and says false.
    @Step private mutating func startWalk() -> Bool {
        let root = roots[admitted - 1]
        if visited[root - 1] {
            if value[root - 1] > 0 {
                counts[value[root - 1] - 1] += 1
            }
            return false
        }
        visited[root - 1] = true
        frames.append(root)
        cursors.append(offsets[root - 1])
        return true
    }

    /// Walks down to a node whose children are all read and takes it off the walk to number it. False when the
    /// walk is over.
    private func finishNext() async throws -> Bool {
        while try await descend() {}
        return try await leave()
    }

    /// Reads the next child of the deepest node: counts a use of a visited one, or walks into a new one.
    /// False when the deepest node has no child left, or the walk is empty.
    @Step private mutating func descend() -> Bool {
        if frames.count == 0 || cursors[cursors.count - 1] == offsets[frames[frames.count - 1]] {
            return false
        }
        if visited[targets[cursors[cursors.count - 1]] - 1] {
            if value[targets[cursors[cursors.count - 1]] - 1] > 0 {
                counts[value[targets[cursors[cursors.count - 1]] - 1] - 1] += 1
            }
            cursors[cursors.count - 1] += 1
            return true
        }
        let child = targets[cursors[cursors.count - 1]]
        visited[child - 1] = true
        frames.append(child)
        cursors = Array(cursors.dropLast()) + [cursors[cursors.count - 1] + 1, offsets[child - 1]]
        return true
    }

    /// Takes the deepest node off the walk to number it. False when the walk is empty: it is over.
    @Step private mutating func leave() -> Bool {
        if frames.count == 0 {
            return false
        }
        node = frames[frames.count - 1]
        frames.remove(at: frames.count - 1)
        cursors.remove(at: cursors.count - 1)
        return true
    }

    /// Finds the class of the node's key and records the node in it. A new key opens a class whose
    /// cost `price` sums first: true. A node with no code or an unnumbered child gets no class.
    ///
    /// The Swift name cannot be `number`, the class field's name; `@TLAName` keeps the formal action
    /// `number`, and the exporter then names the field `number2`. `ValueNumberingModelTests` pins both names.
    @TLAName("number")
    @Step private mutating func numberNode() -> Bool {
        if code[node - 1] == 0
            || !(offsets[node - 1]..<offsets[node])
                .allSatisfy({ child in value[targets[child] - 1] > 0 }) {
            return false
        }
        let key = [code[node - 1]] + (offsets[node - 1]..<offsets[node]).map { child in
            value[targets[child] - 1]
        }
        if classes.keys.contains(key) {
            number = classes[key, default: 0]
            record()
            return false
        }
        number = counts.count + 1
        classes.updateValue(number, forKey: key)
        counts.append(0)
        costs.append(offsets[node - 1] == offsets[node] ? 0 : 1)
        edge = offsets[node - 1]
        return true
    }

    /// Adds the cost of the next child to the new class. Once every child is priced, records the node:
    /// false.
    @Step private mutating func price() -> Bool {
        if edge == offsets[node] {
            record()
            return false
        }
        edge += 1
        let cost = costs[number - 1] + costs[value[targets[edge - 1] - 1] - 1]
        costs[number - 1] = cost < 4 ? cost : 4
        return true
    }

    /// Gives the node its class and counts the use.
    private mutating func record() {
        value[node - 1] = number
        counts[number - 1] += 1
        order.append(node)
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
            let member: Int = frames[depth]
            let isOpen: Bool = visited[member - 1] && value[member - 1] == 0 && !order.contains(member)
            return isOpen && (depth == 0 || targets[cursors[depth - 1] - 1] == member)
                && ((depth + 1)..<frames.count).allSatisfy { deeper in frames[deeper] != member }
        }
    }

    // Each numbered node is in `order` once, has a code, and has the class of its key; every
    // class has a numbered node, and two classes have different keys.
    @Invariant var classesAreTheKeysOfNumberedNodes: Bool {
        let numbered: Bool = (0..<order.count).allSatisfy { slot in
            let member: Int = order[slot]
            let eligible: Bool = visited[member - 1] && code[member - 1] > 0
                && value[member - 1] >= 1 && value[member - 1] <= counts.count
            return eligible && order.filter { other in other == member }.count == 1 && hasMatchingClass(member)
        }
        let complete: Bool = numbered && (0..<count).allSatisfy { node in
            value[node] == 0 || order.contains((node + 1))
        }
        return complete && classes.keys.count == counts.count && classes.keys.allSatisfy { key in
            classes[key, default: 0] >= 1 && classes[key, default: 0] <= counts.count
        }
    }

    func hasMatchingClass(_ member: Int) -> Bool {
        let key = [code[member - 1]] + (offsets[member - 1]..<offsets[member]).map { child in
            value[targets[child] - 1]
        }
        return classes[key, default: 0] == value[member - 1]
    }

    // The table is a bijection between keys and their class numbers. At completion each class has a representative.
    @Invariant var classesHaveDistinctKeys: Bool {
        classes.keys.allSatisfy { key in
            classes.keys.filter { other in classes[other, default: 0] == classes[key, default: 0] }.count == 1
        }
        && (position != .finished || (1..<counts.count + 1).allSatisfy { number in value.contains(number) })
    }

    // A node is numbered only after its children: every child of a numbered node has a class
    // that was there before the node's own.
    @Invariant var childrenAreNumberedFirst: Bool {
        (0..<order.count).allSatisfy { slot in
            (offsets[order[slot] - 1]..<offsets[order[slot]]).allSatisfy { edge in
                (1..<(slot + 1)).contains { earlier in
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
        position != .finished || (
            frames.count == 0
                && (0..<roots.count).allSatisfy { root in
                    visited[roots[root] - 1]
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
        (0..<order.count).allSatisfy { slot in
            let member = order[slot]
            let expected = offsets[member - 1] == offsets[member] ? 0 : priced(member, through: offsets[member])
            return costs[value[member - 1] - 1] == expected
        }
    }

    // When the run ends, a class's use count is the number of times the walk met one of its nodes: each time a
    // root names it, and each time a visited node has it as a child. A node met while still open gets no class, so
    // no meeting is lost.
    @Invariant var finishedRunCountsEveryUse: Bool {
        position != .finished || (1..<counts.count + 1).allSatisfy { number in
            let fromRoots = (0..<roots.count).filter { root in value[roots[root] - 1] == number }.count
            let fromChildren = (0..<targets.count).filter { child in
                visited[owner(of: child, from: 1) - 1] && value[targets[child] - 1] == number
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
        position != .finished || visitsExactlyTheRootClosure()
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
}

extension ValueNumbering.Configuration {
    /// Nodes numbered from one: `children[n - 1]` lists the children of node `n` in order, and
    /// `code[n - 1]` its code.
    package init(code: [Int], children: [[Int]], roots: [Int]) {
        self.init(count: code.count, code: code,
                  offsets: children.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(children.joined()), roots: roots)
    }

    /// A step limit no run reaches. Each root takes a `nextRoot` and a `startWalk`, one more `nextRoot` ends
    /// the run, and the walk from a root ends with a last `descend` and a `leave` that finds it empty. Each child
    /// position is read once and priced at most once. Each node takes a last `descend`, a `leave`, a
    /// `numberNode` and a last `price`.
    package var stepBound: Int { 4 * roots.count + 2 * targets.count + 4 * count + 2 }
}
