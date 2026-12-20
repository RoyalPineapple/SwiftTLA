// One empty tree, three singletons, six ordered pairs and five shapes with all three keys.
@TLAModel struct KeyTree {
    indirect enum Tree: Hashable, Sendable {
        case leaf
        case node(Tree, Int, Tree)
    }

    private(set) var tree: Tree = .leaf

    private static func placing(_ branch: Tree, _ value: Int) -> Tree {
        switch branch {
        case .leaf: .node(.leaf, value, .leaf)
        case .node(let left, let key, let right):
            value < key ? .node(placing(left, value), key, right)
                : key < value ? .node(left, key, placing(right, value)) : branch
        }
    }

    private static func size(_ branch: Tree) -> Int {
        switch branch {
        case .leaf: 0
        case .node(let left, _, let right): size(left) + 1 + size(right)
        }
    }

    @Action mutating func insert(@In(1...3) key: Int) {
        tree = Self.placing(tree, key)
    }

    @Invariant var atMostThreeKeys: Bool { Self.size(tree) <= 3 }
}
