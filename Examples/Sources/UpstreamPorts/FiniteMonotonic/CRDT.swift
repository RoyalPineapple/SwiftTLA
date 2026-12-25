// A grow-only counter CRDT, kept finite by subtracting the smallest counter from every counter after a step.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/FiniteMonotonic/MCCRDT.tla
// The base spec is CRDT.tla in the same directory. The published configuration is MCCRDT.cfg.

import SwiftTLA
import SwiftTLAMacros

@TLAName("CRDT") @TLAModel
package struct FiniteCounterCRDT {
    package enum Node: CaseIterable {
        case n1, n2, n3
    }

    @TLAName("Node") package let nodes: Set<Node>

    /// `counter[n][o]`: what node `n` knows of node `o`'s count.
    private(set) package var counter: TotalMap<Node, TotalMap<Node, Int>>

    // Upstream's `ASSUME IsFiniteSet(Node)` holds for every Swift `Set`.
    init(nodes: Set<Node>) {
        self.nodes = nodes
        counter = TotalMap(keys: nodes, repeating: TotalMap(keys: nodes, repeating: 0))
    }

    /// Node `node` counts one more event of its own.
    private mutating func bump(_ node: Node) {
        counter[node][node] += 1
    }

    /// Node `receiver` merges `sender`'s view: the larger of the two counts for every node.
    private mutating func merge(from sender: Node, into receiver: Node) {
        let senderView = counter[sender]
        let receiverView = counter[receiver]
        counter[receiver] = TotalMap(keys: nodes) { node in
            senderView[node] > receiverView[node] ? senderView[node] : receiverView[node]
        }
    }

    /// MCCRDT's `Reduction`: subtract the smallest count anywhere from every count. Comparisons between counts
    /// keep their result, and the counts stay small.
    private mutating func reduce() {
        let counts = Set(nodes.flatMap { node in nodes.map { other in counter[node][other] } })
        let smallest = #choose(from: counts) { count in counts.allSatisfy { count <= $0 } }
        let before = counter
        counter = TotalMap(keys: nodes) { node in
            TotalMap(keys: nodes) { other in before[node][other] - smallest }
        }
    }

    @TLAName("Increment") @Action mutating func increment(@In(\Self.nodes) node: Node) throws {
        bump(node)
    }

    @Fair(.each) @TLAName("Gossip") @Action
    mutating func gossip(@In(\Self.nodes) sender: Node, @In(\Self.nodes) receiver: Node) throws {
        merge(from: sender, into: receiver)
    }

    /// MCCRDT's `Increment(n) \cdot Reduction`: the increment and the reduction are one step.
    @TLAName("IncrementAndReduction") @Action mutating func incrementAndReduce(@In(\Self.nodes) node: Node) throws {
        bump(node)
        reduce()
    }

    /// MCCRDT's `Gossip(n, o) \cdot Reduction`.
    @TLAName("GossipAndReduction") @Action
    mutating func gossipAndReduce(@In(\Self.nodes) sender: Node, @In(\Self.nodes) receiver: Node) throws {
        merge(from: sender, into: receiver)
        reduce()
    }

    @TLAName("Constraint") @Constraint var boundedOwnCounts: Bool {
        nodes.allSatisfy { node in counter[node][node] <= 3 }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(counter.keys) == nodes && counter.values.allSatisfy { view in
            Set(view.keys) == nodes && view.values.allSatisfy { $0 >= 0 }
        }
    }

    /// No node knows more of another node's count than that node itself.
    @TLAName("Safety") @Invariant var safety: Bool {
        nodes.allSatisfy { node in nodes.allSatisfy { other in counter[node][node] >= counter[other][node] } }
    }

    /// Again and again, every node holds the same view.
    @TLAName("Convergence") @AlwaysEventually var convergence: Bool {
        nodes.allSatisfy { node in nodes.allSatisfy { other in counter[node] == counter[other] } }
    }
}
