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
    package typealias Index = Pair<Int,Int>
    package typealias Node = OneOf<Int,Atom>
    package typealias Entry = OneOf<Int,Atom>
    package typealias Arguments = [Entry]
    package typealias Argument = OneOf<Arguments,Atom>
    package typealias Reply = OneOf<String,Atom>
    @TLAName("MaxKey") package let maxKey: Int
    @TLAName("MaxNode") package let maxNode: Int
    @TLAName("MaxOccupancy") package let capacity: Int
    @TLAName("Vals") package let values: Set<Atom>

    private(set) package var isLeaf: [Int: Bool]
    private(set) package var keysOf: [Int: Set<Int>]
    private(set) package var childOf: [Index: Node]
    private(set) package var lastOf: [Int: Node]
    private(set) package var valOf: [Index: Atom]
    private(set) package var root: Int
    private(set) package var focus: Node = Node.second(Atom.absent)
    private(set) package var toSplit: [Int] = [Int]()
    private(set) package var op: Reply = Reply.second(Atom.absent)
    private(set) package var args: Argument = Argument.second(Atom.absent)
    private(set) package var ret: Reply = Reply.second(Atom.absent)
    private(set) package var state: Atom = .ready

    static let noNode: Node = Node.second(Atom.absent)
    static let noReply: Reply = Reply.second(Atom.absent)
    var keys: ClosedRange<Int> { 1...maxKey }
    var nodes: Set<Int> { Set(1...maxNode) }
    var indices: Set<Index> { Self.allIndices(maxNode, maxKey) }
    var free: Set<Int> { nodes.filter { n in isLeaf[n]! && keysOf[n]!.isEmpty } }
    var leaves: Set<Int> { nodes.filter { n in isLeaf[n]! } }
    var inners: Set<Int> { nodes.subtracting(leaves) }

    init(maxKey: Int, maxNode: Int, capacity: Int, values: Set<Atom>) {
        self.maxKey = maxKey
        self.maxNode = maxNode
        self.capacity = capacity
        self.values = values
        isLeaf = Dictionary(uniqueKeysWithValues: (1...maxNode).map { n in (n, true) })
        keysOf = Dictionary(uniqueKeysWithValues: (1...maxNode).map { n in (n, Set<Int>()) })
        childOf = Dictionary(uniqueKeysWithValues: Self.allIndices(maxNode, maxKey).map { index in (index, Self.noNode) })
        lastOf = Dictionary(uniqueKeysWithValues: (1...maxNode).map { n in (n, Self.noNode) })
        valOf = Dictionary(uniqueKeysWithValues: Self.allIndices(maxNode, maxKey).map { index in (index, Atom.absent) })
        // Every node starts as an empty leaf, so every node is eligible to become the root.
        root = #choose(from: Set(1...maxNode)) { _ in true }
    }

    static func allIndices(_ maxNode: Int, _ maxKey: Int) -> Set<Index> {
        Set((1...maxNode).flatMap { n in (1...maxKey).map { k in Pair(first: n, second: k) } })
    }

    @TLAName("ClosestLarger")
    static func closestLarger(_ keys: Set<Int>, _ key: Int) -> Int {
        #choose(from: keys) { i in i > key && keys.allSatisfy { j in j <= key || i <= j } }
    }

    @TLAName("FindLeafNode")
    static func findLeaf(
        _ key: Int, _ root: Int, _ isLeaf: [Int: Bool], _ keysOf: [Int: Set<Int>], _ childOf: [Index: Node], _ lastOf: [Int: Node]
    ) -> Int {
        func walk(_ n: Int) -> Int {
            guard !isLeaf[n]! else { return n }
            let keys = keysOf[n]!
            let child = keys.contains { j in j > key }
                ? childOf[Pair(first: n, second: closestLarger(keys, key))]! : lastOf[n]!
            return walk(child.firstValue!)
        }
        return walk(root)
    }

    @TLAName("ParentOf")
    static func parentNode(_ n: Int, _ nodes: Set<Int>, _ keys: Set<Int>, _ lastOf: [Int: Node], _ childOf: [Index: Node]) -> Int {
        #choose(from: nodes) { p in lastOf[p]! == Node.first(n)
            || keys.contains { k in childOf[Pair(first: p, second: k)]! == Node.first(n) } }
    }

    @TLAName("PivotOf")
    static func pivotKey(_ keys: Set<Int>) -> Int {
        #choose(from: keys) { k in keys.filter { x in x < k }.count == keys.count / 2 }
    }

    static func splitValues(_ indices: Set<Index>, _ values: [Index: Atom], _ oldKeys: Set<Int>, _ left: Int, _ right: Int, _ pivot: Int)
        -> [Index: Atom] {
        Dictionary(uniqueKeysWithValues: indices.map { index in
            (index, oldKeys.contains(index.second) && index.second >= pivot && index.first == left ? Atom.absent
                : (oldKeys.contains(index.second) && index.second >= pivot && index.first == right
                    ? values[Pair(first: left, second: index.second)]! : values[index]!))
        })
    }

    @Fair(on: \Self.op) @TLAName("GetReq") @Action mutating func get(@In(\Self.keys) k: Int) throws {
        try #when(state == .ready)
        op = Reply.first("get")
        args = Argument.first([Entry.first(k)])
        ret = Self.noReply
        state = .get
    }

    @TLAName("InsertReq") @Action mutating func insert(@In(\Self.keys) k: Int, @In(\Self.values) v: Atom) throws {
        try #when(state == .ready)
        op = Reply.first("insert")
        args = Argument.first([Entry.first(k), Entry.second(v)])
        ret = Self.noReply
        state = .find
    }

    @TLAName("UpdateReq") @Action mutating func update(@In(\Self.keys) k: Int, @In(\Self.values) v: Atom) throws {
        try #when(state == .ready)
        op = Reply.first("update")
        args = Argument.first([Entry.first(k), Entry.second(v)])
        ret = Self.noReply
        focus = Node.first(Self.findLeaf(k, root, isLeaf, keysOf, childOf, lastOf))
        state = .update
    }

    @TLAName("GetValue") @Action mutating func read() throws {
        try #when(state == .get)
        let k = args.firstValue![0].firstValue!
        let leaf = Self.findLeaf(k, root, isLeaf, keysOf, childOf, lastOf)
        ret = Reply.second(keysOf[leaf]!.contains(k) ? valOf[Pair(first: leaf, second: k)]! : Atom.missing)
        state = .ready
    }

    @TLAName("UpdateLeaf") @Action mutating func replace() throws {
        try #when(state == .update)
        let k = args.firstValue![0].firstValue!
        let n = focus.firstValue!
        if keysOf[n]!.contains(k) {
            valOf[Pair(first: n, second: k)] = args.firstValue![1].secondValue!
            ret = Reply.first("ok")
        } else {
            ret = Reply.first("error")
        }
        focus = Self.noNode
        state = .ready
    }

    @TLAName("FindLeafToAdd") @Action mutating func find() throws {
        try #when(state == .find)
        let n = Self.findLeaf(args.firstValue![0].firstValue!, root, isLeaf, keysOf, childOf, lastOf)
        focus = Node.first(n)
        toSplit = keysOf[n]!.count == capacity ? [n] : [Int]()
        state = keysOf[n]!.count == capacity ? Atom.which : Atom.add
    }

    @TLAName("WhichToSplit") @Action mutating func split() throws {
        try #when(state == .which)
        let n = toSplit[0]
        if n == root {
            state = isLeaf[n]! ? Atom.rootLeaf : Atom.rootInner
        } else {
            let parent = Self.parentNode(n, nodes, Set(keys), lastOf, childOf)
            if keysOf[parent]!.count == capacity {
                toSplit = [parent] + toSplit
            } else {
                state = isLeaf[n]! ? Atom.splitLeaf : Atom.splitInner
            }
        }
    }

    @TLAName("AddToLeaf") @Action mutating func add() throws {
        try #when(state == .add)
        let k = args.firstValue![0].firstValue!
        let n = focus.firstValue!
        if !keysOf[n]!.contains(k) {
            valOf[Pair(first: n, second: k)] = args.firstValue![1].secondValue!
            keysOf[n]!.insert(k)
            ret = Reply.first("ok")
        } else {
            ret = Reply.first("error")
        }
        state = .ready
    }

    @TLAName("SplitLeaf") @Action mutating func leaf() throws {
        try #when(state == .splitLeaf)
        let left = toSplit[0]
        let right = #choose(from: free) { _ in true }
        let parent = Self.parentNode(left, nodes, Set(keys), lastOf, childOf)
        let oldKeys = keysOf[left]!
        let pivot = Self.pivotKey(oldKeys)
        let wasLast = lastOf[parent]! == Node.first(left)
        let parentKey = wasLast ? pivot : #choose(from: keysOf[parent]!) { key in
            childOf[Pair(first: parent, second: key)]! == Node.first(left)
        }
        if wasLast {
            lastOf[parent] = Node.first(right)
        } else {
            childOf[Pair(first: parent, second: parentKey)] = Node.first(right)
        }
        isLeaf[right] = true
        keysOf[parent]!.insert(pivot)
        keysOf[left] = oldKeys.filter { k in k < pivot }
        keysOf[right] = oldKeys.filter { k in k >= pivot }
        childOf[Pair(first: parent, second: pivot)] = Node.first(left)
        valOf = Self.splitValues(indices, valOf, oldKeys, left, right, pivot)
        focus = Node.first(args.firstValue![0].firstValue! < pivot ? left : right)
        state = .add
    }

    @TLAName("SplitRootLeaf") @Action mutating func rootLeaf() throws {
        try #when(state == .rootLeaf)
        let left = toSplit[0]
        let right = #choose(from: free) { _ in true }
        let parent = #choose(from: free.subtracting([right])) { _ in true }
        let oldKeys = keysOf[left]!
        let pivot = Self.pivotKey(oldKeys)
        root = parent
        isLeaf[parent] = false
        lastOf[parent] = Node.first(right)
        isLeaf[right] = true
        keysOf[parent]!.insert(pivot)
        keysOf[left] = oldKeys.filter { k in k < pivot }
        keysOf[right] = oldKeys.filter { k in k >= pivot }
        childOf[Pair(first: parent, second: pivot)] = Node.first(left)
        valOf = Self.splitValues(indices, valOf, oldKeys, left, right, pivot)
        focus = Node.first(args.firstValue![0].firstValue! < pivot ? left : right)
        state = .add
    }

    @TLAName("SplitRootInner") @Action mutating func rootInner() throws {
        try #when(state == .rootInner)
        let left = toSplit[0]
        let right = #choose(from: free) { _ in true }
        let parent = #choose(from: free.subtracting([right])) { _ in true }
        let oldKeys = keysOf[left]!
        let pivot = Self.pivotKey(oldKeys)
        let oldChildren = childOf
        let oldLast = lastOf[left]!
        root = parent
        isLeaf[parent] = false
        lastOf[parent] = Node.first(right)
        isLeaf[right] = false
        keysOf[parent]!.insert(pivot)
        keysOf[left] = oldKeys.filter { k in k < pivot }
        keysOf[right] = oldKeys.filter { k in k > pivot }
        childOf = Dictionary(uniqueKeysWithValues: indices.map { index in
            (index, index.first == parent && index.second == pivot ? Node.first(left)
                : (oldKeys.contains(index.second) && index.second > pivot && index.first == left ? Self.noNode
                    : (oldKeys.contains(index.second) && index.second > pivot && index.first == right
                        ? oldChildren[Pair(first: left, second: index.second)]! : oldChildren[index]!)))
        })
        lastOf[left] = oldChildren[Pair(first: left, second: pivot)]!
        lastOf[right] = oldLast
        toSplit = [Int]()
        state = .add
    }

    var validNodes: Set<Node> { Set(nodes.map { n in Node.first(n) }).union([Self.noNode]) }
    var validRequest: Bool {
        op == Self.noReply || op == Reply.first("get") || op == Reply.first("insert") || op == Reply.first("update")
    }
    var validResponse: Bool {
        ret == Self.noReply || ret == Reply.second(Atom.missing) || ret == Reply.first("ok") || ret == Reply.first("error")
            || values.contains { value in ret == Reply.second(value) }
    }
    static let phases = Set([
        Atom.ready, Atom.get, Atom.find, Atom.which, Atom.add,
        Atom.splitLeaf, Atom.splitInner, Atom.rootLeaf, Atom.rootInner, Atom.update,
    ])

    @TLAName("TypeOk") @Invariant var typeOK: Bool {
        nodes.contains(root) && validNodes.contains(focus) && Set(isLeaf.keys) == nodes && Set(keysOf.keys) == nodes
            && Set(childOf.keys) == indices && Set(lastOf.keys) == nodes && Set(valOf.keys) == indices
            && nodes.allSatisfy { n in keysOf[n]!.isSubset(of: Set(keys)) && validNodes.contains(lastOf[n]!) }
            && indices.allSatisfy { index in validNodes.contains(childOf[index]!)
                && values.union([Atom.absent]).contains(valOf[index]!) }
            && toSplit.allSatisfy { n in nodes.contains(n) } && validRequest && validResponse
            && Self.phases.contains(state)
    }

    @TLAName("InnersMustHaveLast") @Invariant var innerNodesHaveLast: Bool { inners.allSatisfy { n in lastOf[n]! != Self.noNode } }
    @TLAName("LeavesCantHaveLast") @Invariant var leavesHaveNoLast: Bool { leaves.allSatisfy { n in lastOf[n]! == Self.noNode } }
    @TLAName("KeyOrderPreserved") @Invariant var keyOrder: Bool {
        inners.allSatisfy { n in keysOf[n]!.allSatisfy { k in
            keysOf[childOf[Pair(first: n, second: k)]!.firstValue!]!.allSatisfy { j in j < k }
        } }
    }
    @TLAName("KeysInLeavesAreUnique") @Invariant var distinctLeafKeys: Bool {
        leaves.allSatisfy { a in leaves.allSatisfy { b in a == b || keysOf[a]!.intersection(keysOf[b]!).isEmpty } }
    }
    @TLAName("FreeNodesRemain") @Invariant var freeNodesRemain: Bool { !free.isEmpty }
}

package enum BoundedBTreeChecks {
    package typealias Run = BoundedBTree.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        configuration: .init(maxKey: 4, maxNode: 8, capacity: 2, values: [.x, .y, .z]),
        checking: [.TypeOk, .InnersMustHaveLast, .LeavesCantHaveLast, .KeyOrderPreserved, .KeysInLeavesAreUnique, .FreeNodesRemain])
}
