/// A node of a `NumberedGraph`, counted from zero. The models count nodes from one; only this file converts.
package struct NodeID: Hashable, Sendable {
    package let index: Int

    package init(_ index: Int) { self.index = index }
}

extension NumberedGraph {
    /// Builds a graph one node at a time. Nodes are numbered in the order they are added, and an edge may lead to a
    /// node that is added later.
    package struct Builder: Sendable {
        private var offsets = [0]
        private var targets: [Int] = []

        package init(nodeCapacity: Int = 0) { offsets.reserveCapacity(nodeCapacity + 1) }

        /// Adds the next node, with its edges in the order a search reads them.
        package mutating func addNode(successors: some Sequence<NodeID>) {
            for successor in successors { targets.append(successor.index + 1) }
            offsets.append(targets.count)
        }

        package func graph() -> NumberedGraph {
            NumberedGraph(count: offsets.count - 1, offsets: offsets, targets: targets)
        }
    }

    /// `successors[n]` lists the nodes that the edges of node `n` lead to, in the order a search reads them.
    package init(successors: [[NodeID]]) {
        var builder = Builder(nodeCapacity: successors.count)
        for targets in successors { builder.addNode(successors: targets) }
        self = builder.graph()
    }

    /// The strongly connected components, in the order Tarjan's algorithm finishes them: roots in node order, edges
    /// in edge order. An edge that leaves a component leads to one that finished earlier.
    ///
    /// This is one run of the machine generated from the `StronglyConnectedComponents` model, which TLC checks.
    package func stronglyConnectedComponents() throws -> Partition {
        let state = try StronglyConnectedComponents.run(.init(count: count, offsets: offsets, targets: targets))
        return Partition(count: state.components, component: state.component.map { $0 - 1 })
    }
}

/// The nodes of a graph divided into components, numbered from zero.
package struct Partition: Sendable {
    /// The number of components.
    package let count: Int
    /// For each node, its component.
    private let component: [Int]
    /// The nodes in component order, and within a component in node order.
    private let nodes: [NodeID]
    /// Where each component starts in `nodes`, and one more entry for the end.
    private let starts: [Int]

    fileprivate init(count: Int, component: [Int]) {
        var starts = [Int](repeating: 0, count: count + 1)
        for number in component { starts[number + 1] += 1 }
        for number in 0..<count { starts[number + 1] += starts[number] }
        var next = starts
        var nodes = [NodeID](repeating: NodeID(0), count: component.count)
        for (node, number) in component.enumerated() {
            nodes[next[number]] = NodeID(node)
            next[number] += 1
        }
        self.count = count
        self.component = component
        self.nodes = nodes
        self.starts = starts
    }

    package func component(of node: NodeID) -> Int { component[node.index] }

    /// The nodes of a component, in node order.
    package func members(of component: Int) -> ArraySlice<NodeID> { nodes[starts[component]..<starts[component + 1]] }
}
