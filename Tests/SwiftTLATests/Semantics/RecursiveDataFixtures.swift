import SwiftTLA
import SwiftTLAMacros

/// A binary search tree held in state as an `indirect enum`, built in the steps through recursive helper functions
/// that `switch` over it with payload bindings. Three steps insert 1, 2 and 3; inserting a key that is already there
/// leaves the tree as it is.
///
/// Hand count of its states: every tree is a binary search tree over a subset of {1, 2, 3}, and every such tree is
/// reached (insert its keys root first). The empty tree: 1. One key: 3. Two keys: 3 pairs, each with 2 shapes (the
/// first key inserted is the root): 6. Three keys: the 6 insertion orders give 5 shapes (2-1-3 and 2-3-1 are one
/// tree): 5. Total: 15 states. Each has 3 successors: 45 transitions.
@TLAModel
struct SearchTreeProbe {
    indirect enum Tree: Hashable, Sendable {
        case leaf
        case node(Tree, Int, Tree)
    }

    private(set) var tree: Tree = Tree.leaf

    static func insert(_ tree: Tree, _ value: Int) -> Tree {
        switch tree {
        case .leaf:
            .node(.leaf, value, .leaf)
        case .node(let left, let key, let right):
            value < key ? .node(insert(left, value), key, right)
                : key < value ? .node(left, key, insert(right, value)) : tree
        }
    }

    static func size(_ tree: Tree) -> Int {
        switch tree {
        case .leaf: 0
        case .node(let left, _, let right): size(left) + 1 + size(right)
        }
    }

    static func contains(_ tree: Tree, _ value: Int) -> Bool {
        switch tree {
        case .leaf: false
        case .node(let left, let key, let right):
            value == key || (value < key ? contains(left, value) : contains(right, value))
        }
    }

    @Action("insertOne") mutating func insertOne() { tree = Self.insert(tree, 1) }
    @Action("insertTwo") mutating func insertTwo() { tree = Self.insert(tree, 2) }
    @Action("insertThree") mutating func insertThree() { tree = Self.insert(tree, 3) }

    @Invariant("AtMostThreeKeys") var atMostThreeKeys: Bool { Self.size(tree) <= 3 }
    @Invariant("OnlyInsertedKeys") var onlyInsertedKeys: Bool { !Self.contains(tree, 4) }
}

/// The source of the recursive-data probe models the compiler does not accept yet, compiled from text.
enum RecursiveDataProbeSource {
    static let nestedNodeName = "NestedNodeProbe"

    /// A recursive struct through an array. `grow` makes the current root the only child of a new root one larger,
    /// up to a root of 3: 4 states.
    static let nestedNodeStates = 4

    static let nestedNode = """
        @TLAModel
        struct NestedNodeProbe {
            struct Node: Hashable, Sendable {
                let value: Int
                let children: [Node]
            }

            var root: Node = Node(value: 0, children: [])

            static func total(_ nodes: [Node]) -> Int {
                nodes.isEmpty ? 0 : nodes[0].value + total(nodes[0].children) + total(Array(nodes.dropFirst()))
            }

            @Action("grow") mutating func grow() throws {
                try require(root.value < 3)
                root = Node(value: root.value + 1, children: [root])
            }

            @Invariant("TotalIsTriangular") var totalIsTriangular: Bool {
                2 * Self.total([root]) == root.value * (root.value + 1)
            }
        }
        """
}

/// `SearchTreeProbe` over the keys 1 through `keys`, for the state-space benchmark: one parameterized step inserts any
/// key. Its states are the binary search trees over the subsets of the keys, `sum over k of C(keys, k) * Catalan(k)`.
@TLAModel
struct SearchTreeGrowth {
    @TLADomain(IntRange(1, through: 7)) package let keys: Int

    indirect enum Tree: Hashable, Sendable {
        case leaf
        case node(Tree, Int, Tree)
    }

    private(set) var tree: Tree = Tree.leaf
    var keyDomain: ClosedRange<Int> { 1...keys }

    static func insert(_ tree: Tree, _ value: Int) -> Tree {
        switch tree {
        case .leaf:
            .node(.leaf, value, .leaf)
        case .node(let left, let key, let right):
            value < key ? .node(insert(left, value), key, right)
                : key < value ? .node(left, key, insert(right, value)) : tree
        }
    }

    @Action("insert") mutating func insert(@In(\Self.keyDomain) key: Int) {
        tree = Self.insert(tree, key)
    }
}

/// An enum with a labelled `String` payload in state: the authored payload is a Swift `String`, which the generated
/// machine converts to and from its formal strings at the case and at the `switch`.
@TLAModel
struct NamedEventProbe {
    enum Event: Hashable, Sendable {
        case none
        case named(label: String, count: Int)
    }

    private(set) var event: Event = Event.none

    static func label(_ event: Event) -> String {
        switch event {
        case .none: ""
        case .named(let text, _): text
        }
    }

    static func count(_ event: Event) -> Int {
        switch event {
        case .none: 0
        case .named(_, let times): times
        }
    }

    static func repeated(_ event: Event) -> Event {
        .named(label: label(event), count: count(event) + 1)
    }

    @Action("start") mutating func start() throws {
        try require(Self.count(event) == 0)
        event = Event.named(label: "go", count: 1)
    }

    @Action("repeatLast") mutating func repeatLast() throws {
        try require(Self.count(event) > 0 && Self.count(event) < 3)
        event = Self.repeated(event)
    }

    @Invariant("LabelIsGo") var labelIsGo: Bool { Self.label(event) == "" || Self.label(event) == "go" }
}

@TLAModel
struct NestedVariantTypeOKProbe {
    enum Payload: Hashable, Sendable {
        case empty
        case number(Int)
    }

    enum Envelope: Hashable, Sendable {
        case empty
        case nested(Payload)
    }

    private(set) var envelope: Envelope = Envelope.empty

    @Action("store") mutating func store() { envelope = Envelope.nested(Payload.number(1)) }
}
