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
enum SearchTreeProbe {
    indirect enum Tree: Hashable, Sendable {
        case leaf
        case node(Tree, Int, Tree)
    }

    struct State {
        var tree: Tree = .leaf
    }

    enum Action: String, CaseIterable, Sendable {
        case insertOne
        case insertTwo
        case insertThree
    }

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

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SearchTreeProbe") { state in
            Do(Action.insertOne) { state.tree.set(insert(state.tree, 1)) }
            Do(Action.insertTwo) { state.tree.set(insert(state.tree, 2)) }
            Do(Action.insertThree) { state.tree.set(insert(state.tree, 3)) }
            Invariant("AtMostThreeKeys") { size(state.tree) <= 3 }
            Invariant("OnlyInsertedKeys") { !contains(state.tree, 4) }
        }
    }
}

/// The source of the recursive-data probe models the compiler does not accept yet, compiled from text.
enum RecursiveDataProbeSource {
    static let nestedNodeName = "NestedNodeProbe"

    /// A recursive struct through an array. `grow` makes the current root the only child of a new root one larger,
    /// up to a root of 3: 4 states.
    static let nestedNodeStates = 4

    static let nestedNode = """
        @TLAModel
        enum NestedNodeProbe {
            struct Node: Hashable, Sendable {
                var value: Int
                var children: [Node]
            }

            struct State {
                var root: Node = Node(value: 0, children: [])
            }

            enum Action: String, CaseIterable, Sendable {
                case grow
            }

            static func total(_ nodes: [Node]) -> Int {
                nodes.isEmpty ? 0 : nodes[0].value + total(nodes[0].children) + total(Array(nodes.dropFirst()))
            }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, named: "NestedNodeProbe") { state in
                    Do(Action.grow) {
                        Guard(state.root.value < 3)
                        state.root.set(Node(value: state.root.value + 1, children: [state.root]))
                    }
                    Invariant("TotalIsTriangular") { 2 * total([state.root]) == state.root.value * (state.root.value + 1) }
                }
            }
        }
        """
}

/// `SearchTreeProbe` over the keys 1 through `keys`, for the state-space benchmark: one parameterized step inserts any
/// key. Its states are the binary search trees over the subsets of the keys, `sum over k of C(keys, k) * Catalan(k)`.
@TLAModel
enum SearchTreeGrowth {
    struct Configuration {
        @TLADomain(IntRange(1, through: 7)) package let keys: Int
    }

    indirect enum Tree: Hashable, Sendable {
        case leaf
        case node(Tree, Int, Tree)
    }

    struct State {
        var tree: Tree = .leaf
    }

    enum Action: Hashable, Sendable {
        case insert(key: Int)
    }

    static func insert(_ tree: Tree, _ value: Int) -> Tree {
        switch tree {
        case .leaf:
            .node(.leaf, value, .leaf)
        case .node(let left, let key, let right):
            value < key ? .node(insert(left, value), key, right)
                : key < value ? .node(left, key, insert(right, value)) : tree
        }
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SearchTreeGrowth") { state, config in
            Do(Action.Label.insert, over: IntRange(1, through: config.keys)) { key in
                state.tree.set(insert(state.tree, key))
            }
        }
    }
}

/// An enum with a labelled `String` payload in state: the authored payload is a Swift `String`, which the generated
/// machine converts to and from its formal strings at the case and at the `switch`.
@TLAModel
enum NamedEventProbe {
    enum Event: Hashable, Sendable {
        case none
        case named(label: String, count: Int)
    }

    struct State {
        var event: Event = .none
    }

    enum Action: String, CaseIterable, Sendable {
        case start
        case repeatLast
    }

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

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NamedEventProbe") { state in
            Do(Action.start) {
                Guard(count(state.event) == 0)
                state.event.set(.named(label: "go", count: 1))
            }
            Do(Action.repeatLast) {
                Guard(count(state.event) > 0 && count(state.event) < 3)
                state.event.set(repeated(state.event))
            }
            Invariant("LabelIsGo") { label(state.event) == "" || label(state.event) == "go" }
        }
    }
}

@TLAModel
enum NestedVariantTypeOKProbe {
    enum Payload: Hashable, Sendable {
        case empty
        case number(Int)
    }

    enum Envelope: Hashable, Sendable {
        case empty
        case nested(Payload)
    }

    struct State {
        var envelope: Envelope = .empty
    }

    enum Action: String, CaseIterable, Sendable { case store }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.store) { state.envelope.set(Envelope.nested(Payload.number(1))) }
        }
    }
}
