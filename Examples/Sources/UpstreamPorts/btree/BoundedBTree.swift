// A B-tree answers one get, insert or update request at a time. An insert into a full leaf first splits it, or the
// full root above it, around the median key, so every node keeps at most `MaxOccupancy` keys.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/btree/MCbtree.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("MCbtree") @TLAModel
package struct BoundedBTree {
    /// Upstream `state`: the step the tree takes next. Each case is the model value the configuration names.
    package enum Phase: CaseIterable {
        case ready
        @TLAName("get_value") case getValue
        @TLAName("find_leaf_to_add") case findLeafToAdd
        @TLAName("which_to_split") case whichToSplit
        @TLAName("add_to_leaf") case addToLeaf
        @TLAName("split_leaf") case splitLeaf
        @TLAName("split_inner") case splitInner
        @TLAName("split_root_leaf") case splitRootLeaf
        @TLAName("split_root_inner") case splitRootInner
        @TLAName("update_leaf") case updateLeaf
    }
    /// A stored value from `Vals`, upstream `NIL` for an empty slot, or upstream `MISSING` for a key not in the tree.
    package enum Value: CaseIterable {
        @TLAName("nil") case absent
        case missing, x, y, z
    }
    /// The request names upstream stores in `op` and the replies it stores in `ret`.
    package enum Word: String, CaseIterable, Sendable {
        case get, insert, update, ok, error
    }
    /// Upstream `<<n, k>>`: key slot `key` of node `node`.
    package struct Index: Hashable, Sendable {
        package let node: Int
        package let key: Int
    }
    /// A link to a node, or upstream `NIL` for none.
    package enum Node: Hashable, Sendable {
        case noNode
        case node(Int)
    }
    /// Upstream `args`: `NIL` before the first request, then `<<k>>` for a read or `<<k, v>>` for an insert or update.
    package enum Argument: Hashable, Sendable {
        case noArguments
        case key(Int)
        case entry(key: Int, value: Value)
    }
    /// Upstream `op` and `ret`: a value, such as `NIL` or `MISSING`, or a word, such as "get" or "ok".
    package enum Reply: Hashable, Sendable {
        case atom(Value)
        case word(Word)
    }
    @TLAName("MaxKey") package let maxKey: Int
    @TLAName("MaxNode") package let maxNode: Int
    @TLAName("MaxOccupancy") package let capacity: Int
    @TLAName("Vals") package let values: Set<Value>

    private(set) package var isLeaf: TotalMap<Int, Bool>
    private(set) package var keysOf: TotalMap<Int, Set<Int>>
    private(set) package var childOf: TotalMap<Index, Node>
    private(set) package var lastOf: TotalMap<Int, Node>
    private(set) package var valOf: TotalMap<Index, Value>
    private(set) package var root: Int
    private(set) package var focus: Node = Node.noNode
    private(set) package var toSplit: [Int] = [Int]()
    private(set) package var op: Reply = Reply.atom(Value.absent)
    private(set) package var args: Argument = Argument.noArguments
    private(set) package var ret: Reply = Reply.atom(Value.absent)
    @TLAName("state") private(set) package var phase: Phase = .ready

    static let noReply: Reply = Reply.atom(Value.absent)
    var keys: ClosedRange<Int> { 1...maxKey }
    var nodes: Set<Int> { Set(1...maxNode) }
    var indices: Set<Index> { Self.allIndices(maxNode, maxKey) }
    var free: Set<Int> { nodes.filter { n in isLeaf[n] && keysOf[n].isEmpty } }
    var leaves: Set<Int> { nodes.filter { n in isLeaf[n] } }
    var inners: Set<Int> { nodes.subtracting(leaves) }

    init(maxKey: Int, maxNode: Int, capacity: Int, values: Set<Value>) {
        self.maxKey = maxKey
        self.maxNode = maxNode
        self.capacity = capacity
        self.values = values
        isLeaf = TotalMap(keys: 1...maxNode, repeating: true)
        keysOf = TotalMap(keys: 1...maxNode, repeating: Set<Int>())
        childOf = TotalMap(keys: Self.allIndices(maxNode, maxKey), repeating: Node.noNode)
        lastOf = TotalMap(keys: 1...maxNode, repeating: Node.noNode)
        valOf = TotalMap(keys: Self.allIndices(maxNode, maxKey), repeating: Value.absent)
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
    func findLeaf(_ key: Int) -> Int {
        func walk(_ n: Int) -> Int {
            guard !isLeaf[n] else { return n }
            let nodeKeys = keysOf[n]
            let child = nodeKeys.contains { j in j > key }
                ? childOf[Index(node: n, key: Self.closestLarger(nodeKeys, key))] : lastOf[n]
            // An inner node links every key and its last slot to a node, so the walk never meets `NIL`.
            return switch child {
            case .node(let next): walk(next)
            case .noNode: n
            }
        }
        return walk(root)
    }

    @TLAName("ParentOf")
    func parentOf(_ n: Int) -> Int {
        #choose(from: nodes) { p in lastOf[p] == .node(n)
            || Set(keys).contains { k in childOf[Index(node: p, key: k)] == .node(n) } }
    }

    @TLAName("PivotOf")
    static func pivotKey(_ keys: Set<Int>) -> Int {
        #choose(from: keys) { k in keys.filter { x in x < k }.count == keys.count / 2 }
    }

    /// The node `focus` names. `UpdateReq`, `FindLeafToAdd`, `SplitLeaf` and `SplitRootLeaf` set it before a step
    /// reads it.
    var focusedNode: Int { #choose(from: nodes) { n in focus == .node(n) } }

    /// `valOf` after a split moves the keys of `oldKeys` at or above `pivot` from `left` to `right`.
    func splitValues(_ oldKeys: Set<Int>, _ left: Int, _ right: Int, _ pivot: Int) -> TotalMap<Index, Value> {
        TotalMap(keys: indices) { index in
            oldKeys.contains(index.key) && index.key >= pivot && index.node == left ? Value.absent
                : (oldKeys.contains(index.key) && index.key >= pivot && index.node == right
                    ? valOf[Index(node: left, key: index.key)] : valOf[index])
        }
    }

    /// Whether `child` is a node whose keys are all below `k`.
    func keysBelow(_ child: Node, _ k: Int) -> Bool {
        switch child {
        case .node(let c): keysOf[c].allSatisfy { j in j < k }
        case .noNode: false
        }
    }

    @Fair(on: \Self.op) @TLAName("GetReq") @Action mutating func getRequest(@In(\Self.keys) k: Int) throws {
        try #when(phase == .ready)
        op = .word(.get)
        args = .key(k)
        ret = Self.noReply
        phase = .getValue
    }

    @TLAName("InsertReq") @Action mutating func insertRequest(@In(\Self.keys) k: Int, @In(\Self.values) v: Value) throws {
        try #when(phase == .ready)
        op = .word(.insert)
        args = .entry(key: k, value: v)
        ret = Self.noReply
        phase = .findLeafToAdd
    }

    @TLAName("UpdateReq") @Action mutating func updateRequest(@In(\Self.keys) k: Int, @In(\Self.values) v: Value) throws {
        try #when(phase == .ready)
        op = .word(.update)
        args = .entry(key: k, value: v)
        ret = Self.noReply
        focus = .node(findLeaf(k))
        phase = .updateLeaf
    }

    // Each request stores its arguments before it leaves `ready`: `GetReq` a key, `InsertReq` and `UpdateReq` a key and
    // a value. Upstream reads them as `args[1]` and `args[2]`. Here a step matches the shape its phase was entered
    // with and refuses any other shape, which no reachable state holds.

    @TLAName("GetValue") @Action mutating func getValue() throws {
        try #when(phase == .getValue)
        switch args {
        case .key(let k):
            let leaf = findLeaf(k)
            ret = .atom(keysOf[leaf].contains(k) ? valOf[Index(node: leaf, key: k)] : .missing)
        default: try #when(false, "GetValue needs a key to read")
        }
        phase = .ready
    }

    @TLAName("UpdateLeaf") @Action mutating func updateLeaf() throws {
        try #when(phase == .updateLeaf)
        switch args {
        case .entry(let k, let v):
            let leaf = focusedNode
            if keysOf[leaf].contains(k) {
                valOf[Index(node: leaf, key: k)] = v
                ret = .word(.ok)
            } else {
                ret = .word(.error)
            }
        default: try #when(false)
        }
        focus = .noNode
        phase = .ready
    }

    @TLAName("FindLeafToAdd") @Action mutating func findLeafToAdd() throws {
        try #when(phase == .findLeafToAdd)
        switch args {
        case .entry(let k, _):
            let leaf = findLeaf(k)
            let full = keysOf[leaf].count == capacity
            focus = .node(leaf)
            toSplit = full ? [leaf] : [Int]()
            phase = full ? .whichToSplit : .addToLeaf
        default: try #when(false)
        }
    }

    /// Walks up from the full leaf while the parent is full too, so the topmost full node splits first.
    @TLAName("WhichToSplit") @Action mutating func whichToSplit() throws {
        try #when(phase == .whichToSplit)
        let n = toSplit[0]
        if n == root {
            phase = isLeaf[n] ? .splitRootLeaf : .splitRootInner
        } else {
            let parent = parentOf(n)
            if keysOf[parent].count == capacity {
                toSplit = [parent] + toSplit
            } else {
                phase = isLeaf[n] ? .splitLeaf : .splitInner
            }
        }
    }

    @TLAName("AddToLeaf") @Action mutating func addToLeaf() throws {
        try #when(phase == .addToLeaf)
        switch args {
        case .entry(let k, let v):
            let leaf = focusedNode
            if !keysOf[leaf].contains(k) {
                valOf[Index(node: leaf, key: k)] = v
                keysOf[leaf].insert(k)
                ret = .word(.ok)
            } else {
                ret = .word(.error)
            }
        default: try #when(false)
        }
        phase = .ready
    }

    @TLAName("SplitLeaf") @Action mutating func splitLeaf() throws {
        try #when(phase == .splitLeaf)
        let left = toSplit[0]
        let right = #choose(from: free) { _ in true }
        let parent = parentOf(left)
        let oldKeys = keysOf[left]
        let pivot = Self.pivotKey(oldKeys)
        let wasLast = lastOf[parent] == .node(left)
        let parentKey = wasLast ? pivot : #choose(from: keysOf[parent]) { key in
            childOf[Index(node: parent, key: key)] == .node(left)
        }
        switch args {
        case .entry(let k, _): focus = .node(k < pivot ? left : right)
        default: try #when(false)
        }
        if wasLast {
            lastOf[parent] = .node(right)
        } else {
            childOf[Index(node: parent, key: parentKey)] = .node(right)
        }
        isLeaf[right] = true
        keysOf[parent].insert(pivot)
        keysOf[left] = oldKeys.filter { k in k < pivot }
        keysOf[right] = oldKeys.filter { k in k >= pivot }
        childOf[Index(node: parent, key: pivot)] = .node(left)
        valOf = splitValues(oldKeys, left, right, pivot)
        phase = .addToLeaf
    }

    @TLAName("SplitRootLeaf") @Action mutating func splitRootLeaf() throws {
        try #when(phase == .splitRootLeaf)
        let left = toSplit[0]
        let right = #choose(from: free) { _ in true }
        let parent = #choose(from: free.subtracting([right])) { _ in true }
        let oldKeys = keysOf[left]
        let pivot = Self.pivotKey(oldKeys)
        switch args {
        case .entry(let k, _): focus = .node(k < pivot ? left : right)
        default: try #when(false)
        }
        root = parent
        isLeaf[parent] = false
        lastOf[parent] = .node(right)
        isLeaf[right] = true
        keysOf[parent].insert(pivot)
        keysOf[left] = oldKeys.filter { k in k < pivot }
        keysOf[right] = oldKeys.filter { k in k >= pivot }
        childOf[Index(node: parent, key: pivot)] = .node(left)
        valOf = splitValues(oldKeys, left, right, pivot)
        phase = .addToLeaf
    }

    @TLAName("SplitRootInner") @Action mutating func splitRootInner() throws {
        try #when(phase == .splitRootInner)
        let left = toSplit[0]
        let right = #choose(from: free) { _ in true }
        let parent = #choose(from: free.subtracting([right])) { _ in true }
        let oldKeys = keysOf[left]
        let pivot = Self.pivotKey(oldKeys)
        let oldChildren = childOf
        let oldLast = lastOf[left]
        root = parent
        isLeaf[parent] = false
        lastOf[parent] = .node(right)
        isLeaf[right] = false
        keysOf[parent].insert(pivot)
        keysOf[left] = oldKeys.filter { k in k < pivot }
        keysOf[right] = oldKeys.filter { k in k > pivot }
        // The pivot moves up to the new root, so the left half keeps its child as its last link and the keys above
        // the pivot move with their children to the right half.
        childOf = TotalMap(keys: indices) { index in
            index.node == parent && index.key == pivot ? Node.node(left)
                : (oldKeys.contains(index.key) && index.key > pivot && index.node == left ? Node.noNode
                    : (oldKeys.contains(index.key) && index.key > pivot && index.node == right
                        ? oldChildren[Index(node: left, key: index.key)] : oldChildren[index]))
        }
        lastOf[left] = oldChildren[Index(node: left, key: pivot)]
        lastOf[right] = oldLast
        toSplit = [Int]()
        phase = .addToLeaf
    }

    var validNodes: Set<Node> { Set(nodes.map { n in Node.node(n) }).union([Node.noNode]) }
    var validRequest: Bool {
        op == Self.noReply || op == .word(.get) || op == .word(.insert) || op == .word(.update)
    }
    var validResponse: Bool {
        ret == Self.noReply || ret == .atom(.missing) || ret == .word(.ok) || ret == .word(.error)
            || values.contains { value in ret == .atom(value) }
    }

    // `state \in States` needs no test: `Phase` holds exactly the ten upstream states.
    @TLAName("TypeOk") @Invariant var typeOK: Bool {
        nodes.contains(root) && validNodes.contains(focus) && Set(isLeaf.keys) == nodes && Set(keysOf.keys) == nodes
            && Set(childOf.keys) == indices && Set(lastOf.keys) == nodes && Set(valOf.keys) == indices
            && nodes.allSatisfy { n in keysOf[n].isSubset(of: Set(keys)) && validNodes.contains(lastOf[n]) }
            && indices.allSatisfy { index in validNodes.contains(childOf[index])
                && values.union([Value.absent]).contains(valOf[index]) }
            && toSplit.allSatisfy { n in nodes.contains(n) } && validRequest && validResponse
    }

    @TLAName("InnersMustHaveLast") @Invariant var innerNodesHaveLast: Bool { inners.allSatisfy { n in lastOf[n] != .noNode } }
    @TLAName("LeavesCantHaveLast") @Invariant var leavesHaveNoLast: Bool { leaves.allSatisfy { n in lastOf[n] == .noNode } }
    @TLAName("KeyOrderPreserved") @Invariant var keyOrder: Bool {
        inners.allSatisfy { n in keysOf[n].allSatisfy { k in keysBelow(childOf[Index(node: n, key: k)], k) } }
    }
    @TLAName("KeysInLeavesAreUnique") @Invariant var distinctLeafKeys: Bool {
        leaves.allSatisfy { a in leaves.allSatisfy { b in a == b || keysOf[a].intersection(keysOf[b]).isEmpty } }
    }
    @TLAName("FreeNodesRemain") @Invariant var freeNodesRemain: Bool { !free.isEmpty }
}
