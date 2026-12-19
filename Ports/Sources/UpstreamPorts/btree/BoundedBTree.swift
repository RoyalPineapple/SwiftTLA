// The request, search and split phases expose the same twelve state fields as the published B-tree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/btree/MCbtree.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("MCbtree") @TLAModel
package struct BoundedBTree {
    package enum Atom: CaseIterable {
        @TLAName("nil") case absent
        case missing, x, y, z, ready
        @TLAName("get_value") case get
        @TLAName("find_leaf_to_add") case find
        @TLAName("which_to_split") case which
        @TLAName("add_to_leaf") case add
        @TLAName("split_leaf") case splitLeaf
        @TLAName("split_inner") case splitInner
        @TLAName("split_root_leaf") case rootLeaf
        @TLAName("split_root_inner") case rootInner
        @TLAName("update_leaf") case update
    }
    /// Upstream `<<n, k>>`: key slot `key` of node `node`.
    package struct Index: Hashable, Sendable {
        package let node: Int
        package let key: Int
    }
    /// A link to a node, or upstream `nil` for none.
    package enum Node: Hashable, Sendable {
        case noNode
        case node(Int)
    }
    /// Upstream `args`: `nil` before the first request, then `<<k>>` for a read or `<<k, v>>` for an insert or update.
    package enum Argument: Hashable, Sendable {
        case noArguments
        case key(Int)
        case entry(key: Int, value: Atom)
    }
    /// Upstream `op` and `ret`: an atom, such as `nil`, `missing` or a value, or a word, such as "get" or "ok".
    package enum Reply: Hashable, Sendable {
        case atom(Atom)
        case word(String)
    }
    @TLAName("MaxKey") package let maxKey: Int
    @TLAName("MaxNode") package let maxNode: Int
    @TLAName("MaxOccupancy") package let capacity: Int
    @TLAName("Vals") package let values: Set<Atom>

    private(set) package var isLeaf: TotalMap<Int, Bool>
    private(set) package var keysOf: TotalMap<Int, Set<Int>>
    private(set) package var childOf: TotalMap<Index, Node>
    private(set) package var lastOf: TotalMap<Int, Node>
    private(set) package var valOf: TotalMap<Index, Atom>
    private(set) package var root: Int
    private(set) package var focus: Node = Node.noNode
    private(set) package var toSplit: [Int] = [Int]()
    private(set) package var op: Reply = Reply.atom(Atom.absent)
    private(set) package var args: Argument = Argument.noArguments
    private(set) package var ret: Reply = Reply.atom(Atom.absent)
    private(set) package var state: Atom = .ready

    static let noReply: Reply = Reply.atom(Atom.absent)
    var keys: ClosedRange<Int> { 1...maxKey }
    var nodes: Set<Int> { Set(1...maxNode) }
    var indices: Set<Index> { Self.allIndices(maxNode, maxKey) }
    var free: Set<Int> { nodes.filter { n in isLeaf[n] && keysOf[n].isEmpty } }
    var leaves: Set<Int> { nodes.filter { n in isLeaf[n] } }
    var inners: Set<Int> { nodes.subtracting(leaves) }

    init(maxKey: Int, maxNode: Int, capacity: Int, values: Set<Atom>) {
        self.maxKey = maxKey
        self.maxNode = maxNode
        self.capacity = capacity
        self.values = values
        isLeaf = TotalMap(keys: 1...maxNode, repeating: true)
        keysOf = TotalMap(keys: 1...maxNode, repeating: Set<Int>())
        childOf = TotalMap(keys: Self.allIndices(maxNode, maxKey), repeating: Node.noNode)
        lastOf = TotalMap(keys: 1...maxNode, repeating: Node.noNode)
        valOf = TotalMap(keys: Self.allIndices(maxNode, maxKey), repeating: Atom.absent)
        // Every node starts as an empty leaf, so every node is eligible to become the root.
        root = #choose(from: Set(1...maxNode)) { _ in true }
    }

    static func allIndices(_ maxNode: Int, _ maxKey: Int) -> Set<Index> {
        Set((1...maxNode).flatMap { n in (1...maxKey).map { k in Index(node: n, key: k) } })
    }

    @TLAName("ClosestLarger")
    static func closestLarger(_ keys: Set<Int>, _ key: Int) -> Int {
        #choose(from: keys) { i in i > key && keys.allSatisfy { j in j <= key || i <= j } }
    }

    @TLAName("FindLeafNode")
    static func findLeaf(
        _ key: Int, _ root: Int, _ isLeaf: TotalMap<Int, Bool>, _ keysOf: TotalMap<Int, Set<Int>>,
        _ childOf: TotalMap<Index, Node>, _ lastOf: TotalMap<Int, Node>
    ) -> Int {
        func walk(_ n: Int) -> Int {
            guard !isLeaf[n] else { return n }
            let keys = keysOf[n]
            let child = keys.contains { j in j > key }
                ? childOf[Index(node: n, key: closestLarger(keys, key))] : lastOf[n]
            // An inner node links every key and its last slot to a node, so the walk never meets `nil`.
            return switch child {
            case .node(let next): walk(next)
            case .noNode: n
            }
        }
        return walk(root)
    }

    @TLAName("ParentOf")
    static func parentNode(
        _ n: Int, _ nodes: Set<Int>, _ keys: Set<Int>, _ lastOf: TotalMap<Int, Node>, _ childOf: TotalMap<Index, Node>
    ) -> Int {
        #choose(from: nodes) { p in lastOf[p] == Node.node(n)
            || keys.contains { k in childOf[Index(node: p, key: k)] == Node.node(n) } }
    }

    @TLAName("PivotOf")
    static func pivotKey(_ keys: Set<Int>) -> Int {
        #choose(from: keys) { k in keys.filter { x in x < k }.count == keys.count / 2 }
    }

    static func splitValues(
        _ indices: Set<Index>, _ values: TotalMap<Index, Atom>, _ oldKeys: Set<Int>, _ left: Int, _ right: Int, _ pivot: Int
    ) -> TotalMap<Index, Atom> {
        TotalMap(keys: indices) { index in
            oldKeys.contains(index.key) && index.key >= pivot && index.node == left ? Atom.absent
                : (oldKeys.contains(index.key) && index.key >= pivot && index.node == right
                    ? values[Index(node: left, key: index.key)] : values[index])
        }
    }

    /// Whether `child` is a node whose keys are all below `k`.
    static func keysBelow(_ child: Node, _ k: Int, _ keysOf: TotalMap<Int, Set<Int>>) -> Bool {
        switch child {
        case .node(let c): keysOf[c].allSatisfy { j in j < k }
        case .noNode: false
        }
    }

    @Fair(on: \Self.op) @TLAName("GetReq") @Action mutating func get(@In(\Self.keys) k: Int) throws {
        try #when(state == .ready)
        op = Reply.word("get")
        args = Argument.key(k)
        ret = Self.noReply
        state = .get
    }

    @TLAName("InsertReq") @Action mutating func insert(@In(\Self.keys) k: Int, @In(\Self.values) v: Atom) throws {
        try #when(state == .ready)
        op = Reply.word("insert")
        args = Argument.entry(key: k, value: v)
        ret = Self.noReply
        state = .find
    }

    @TLAName("UpdateReq") @Action mutating func update(@In(\Self.keys) k: Int, @In(\Self.values) v: Atom) throws {
        try #when(state == .ready)
        op = Reply.word("update")
        args = Argument.entry(key: k, value: v)
        ret = Self.noReply
        focus = Node.node(Self.findLeaf(k, root, isLeaf, keysOf, childOf, lastOf))
        state = .update
    }

    // Each request stores its arguments before it leaves `ready`: `GetReq` a key, `InsertReq` and `UpdateReq` a key and
    // a value. `UpdateReq`, `FindLeafToAdd` and the splits store the leaf in `focus`. So each step below reads the
    // shape its state was entered with, and its other `switch` cases are never taken.

    @TLAName("GetValue") @Action mutating func read() throws {
        try #when(state == .get)
        switch args {
        case .key(let k):
            let leaf = Self.findLeaf(k, root, isLeaf, keysOf, childOf, lastOf)
            ret = Reply.atom(keysOf[leaf].contains(k) ? valOf[Index(node: leaf, key: k)] : Atom.missing)
        default: break
        }
        state = .ready
    }

    @TLAName("UpdateLeaf") @Action mutating func replace() throws {
        try #when(state == .update)
        switch args {
        case .entry(let k, let v):
            switch focus {
            case .node(let n):
                if keysOf[n].contains(k) {
                    valOf[Index(node: n, key: k)] = v
                    ret = Reply.word("ok")
                } else {
                    ret = Reply.word("error")
                }
            default: break
            }
        default: break
        }
        focus = Node.noNode
        state = .ready
    }

    @TLAName("FindLeafToAdd") @Action mutating func find() throws {
        try #when(state == .find)
        switch args {
        case .entry(let k, _):
            let n = Self.findLeaf(k, root, isLeaf, keysOf, childOf, lastOf)
            focus = Node.node(n)
            toSplit = keysOf[n].count == capacity ? [n] : [Int]()
            state = keysOf[n].count == capacity ? Atom.which : Atom.add
        default: break
        }
    }

    @TLAName("WhichToSplit") @Action mutating func split() throws {
        try #when(state == .which)
        let n = toSplit[0]
        if n == root {
            state = isLeaf[n] ? Atom.rootLeaf : Atom.rootInner
        } else {
            let parent = Self.parentNode(n, nodes, Set(keys), lastOf, childOf)
            if keysOf[parent].count == capacity {
                toSplit = [parent] + toSplit
            } else {
                state = isLeaf[n] ? Atom.splitLeaf : Atom.splitInner
            }
        }
    }

    @TLAName("AddToLeaf") @Action mutating func add() throws {
        try #when(state == .add)
        switch args {
        case .entry(let k, let v):
            switch focus {
            case .node(let n):
                if !keysOf[n].contains(k) {
                    valOf[Index(node: n, key: k)] = v
                    keysOf[n].insert(k)
                    ret = Reply.word("ok")
                } else {
                    ret = Reply.word("error")
                }
            default: break
            }
        default: break
        }
        state = .ready
    }

    @TLAName("SplitLeaf") @Action mutating func leaf() throws {
        try #when(state == .splitLeaf)
        let left = toSplit[0]
        let right = #choose(from: free) { _ in true }
        let parent = Self.parentNode(left, nodes, Set(keys), lastOf, childOf)
        let oldKeys = keysOf[left]
        let pivot = Self.pivotKey(oldKeys)
        let wasLast = lastOf[parent] == Node.node(left)
        let parentKey = wasLast ? pivot : #choose(from: keysOf[parent]) { key in
            childOf[Index(node: parent, key: key)] == Node.node(left)
        }
        if wasLast {
            lastOf[parent] = Node.node(right)
        } else {
            childOf[Index(node: parent, key: parentKey)] = Node.node(right)
        }
        isLeaf[right] = true
        keysOf[parent].insert(pivot)
        keysOf[left] = oldKeys.filter { k in k < pivot }
        keysOf[right] = oldKeys.filter { k in k >= pivot }
        childOf[Index(node: parent, key: pivot)] = Node.node(left)
        valOf = Self.splitValues(indices, valOf, oldKeys, left, right, pivot)
        switch args {
        case .entry(let k, _): focus = Node.node(k < pivot ? left : right)
        default: break
        }
        state = .add
    }

    @TLAName("SplitRootLeaf") @Action mutating func rootLeaf() throws {
        try #when(state == .rootLeaf)
        let left = toSplit[0]
        let right = #choose(from: free) { _ in true }
        let parent = #choose(from: free.subtracting([right])) { _ in true }
        let oldKeys = keysOf[left]
        let pivot = Self.pivotKey(oldKeys)
        root = parent
        isLeaf[parent] = false
        lastOf[parent] = Node.node(right)
        isLeaf[right] = true
        keysOf[parent].insert(pivot)
        keysOf[left] = oldKeys.filter { k in k < pivot }
        keysOf[right] = oldKeys.filter { k in k >= pivot }
        childOf[Index(node: parent, key: pivot)] = Node.node(left)
        valOf = Self.splitValues(indices, valOf, oldKeys, left, right, pivot)
        switch args {
        case .entry(let k, _): focus = Node.node(k < pivot ? left : right)
        default: break
        }
        state = .add
    }

    @TLAName("SplitRootInner") @Action mutating func rootInner() throws {
        try #when(state == .rootInner)
        let left = toSplit[0]
        let right = #choose(from: free) { _ in true }
        let parent = #choose(from: free.subtracting([right])) { _ in true }
        let oldKeys = keysOf[left]
        let pivot = Self.pivotKey(oldKeys)
        let oldChildren = childOf
        let oldLast = lastOf[left]
        root = parent
        isLeaf[parent] = false
        lastOf[parent] = Node.node(right)
        isLeaf[right] = false
        keysOf[parent].insert(pivot)
        keysOf[left] = oldKeys.filter { k in k < pivot }
        keysOf[right] = oldKeys.filter { k in k > pivot }
        childOf = TotalMap(keys: indices) { index in
            index.node == parent && index.key == pivot ? Node.node(left)
                : (oldKeys.contains(index.key) && index.key > pivot && index.node == left ? Node.noNode
                    : (oldKeys.contains(index.key) && index.key > pivot && index.node == right
                        ? oldChildren[Index(node: left, key: index.key)] : oldChildren[index]))
        }
        lastOf[left] = oldChildren[Index(node: left, key: pivot)]
        lastOf[right] = oldLast
        toSplit = [Int]()
        state = .add
    }

    var validNodes: Set<Node> { Set(nodes.map { n in Node.node(n) }).union([Node.noNode]) }
    var validRequest: Bool {
        op == Self.noReply || op == Reply.word("get") || op == Reply.word("insert") || op == Reply.word("update")
    }
    var validResponse: Bool {
        ret == Self.noReply || ret == Reply.atom(Atom.missing) || ret == Reply.word("ok") || ret == Reply.word("error")
            || values.contains { value in ret == Reply.atom(value) }
    }
    static let phases = Set([
        Atom.ready, Atom.get, Atom.find, Atom.which, Atom.add,
        Atom.splitLeaf, Atom.splitInner, Atom.rootLeaf, Atom.rootInner, Atom.update,
    ])

    @TLAName("TypeOk") @Invariant var typeOK: Bool {
        nodes.contains(root) && validNodes.contains(focus) && Set(isLeaf.keys) == nodes && Set(keysOf.keys) == nodes
            && Set(childOf.keys) == indices && Set(lastOf.keys) == nodes && Set(valOf.keys) == indices
            && nodes.allSatisfy { n in keysOf[n].isSubset(of: Set(keys)) && validNodes.contains(lastOf[n]) }
            && indices.allSatisfy { index in validNodes.contains(childOf[index])
                && values.union([Atom.absent]).contains(valOf[index]) }
            && toSplit.allSatisfy { n in nodes.contains(n) } && validRequest && validResponse
            && Self.phases.contains(state)
    }

    @TLAName("InnersMustHaveLast") @Invariant var innerNodesHaveLast: Bool { inners.allSatisfy { n in lastOf[n] != Node.noNode } }
    @TLAName("LeavesCantHaveLast") @Invariant var leavesHaveNoLast: Bool { leaves.allSatisfy { n in lastOf[n] == Node.noNode } }
    @TLAName("KeyOrderPreserved") @Invariant var keyOrder: Bool {
        inners.allSatisfy { n in keysOf[n].allSatisfy { k in
            Self.keysBelow(childOf[Index(node: n, key: k)], k, keysOf)
        } }
    }
    @TLAName("KeysInLeavesAreUnique") @Invariant var distinctLeafKeys: Bool {
        leaves.allSatisfy { a in leaves.allSatisfy { b in a == b || keysOf[a].intersection(keysOf[b]).isEmpty } }
    }
    @TLAName("FreeNodesRemain") @Invariant var freeNodesRemain: Bool { !free.isEmpty }
}

package enum BoundedBTreeChecks {
    package typealias Run = BoundedBTree.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        configuration: .init(maxKey: 4, maxNode: 8, capacity: 2, values: [.x, .y, .z]),
        checking: [.TypeOk, .InnersMustHaveLast, .LeavesCantHaveLast, .KeyOrderPreserved, .KeysInLeavesAreUnique, .FreeNodesRemain])
}
