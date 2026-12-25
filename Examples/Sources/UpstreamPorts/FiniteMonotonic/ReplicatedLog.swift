// An append-only replicated log, kept finite by dropping the prefix every node has executed after a step.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/FiniteMonotonic/MCReplicatedLog.tla
// The base spec is ReplicatedLog.tla in the same directory. The published configuration is MCReplicatedLog.cfg.

import SwiftTLA
import SwiftTLAMacros

@TLAName("ReplicatedLog") @TLAModel
package struct FiniteReplicatedLog {
    package enum Node: CaseIterable {
        case n1, n2, n3
    }

    package enum Transaction: CaseIterable {
        case tx1, tx2
    }

    @TLAName("Node") package let nodes: Set<Node>
    @TLAName("Transaction") package let transactions: Set<Transaction>

    private(set) package var log: [Transaction] = []
    /// `executed[n]`: how many entries of `log` node `n` has executed.
    private(set) package var executed: TotalMap<Node, Int>

    init(nodes: Set<Node>, transactions: Set<Transaction>) {
        self.nodes = nodes
        self.transactions = transactions
        executed = TotalMap(keys: nodes, repeating: 0)
    }

    /// A node that has executed the whole log appends `transaction` and executes it.
    private mutating func write(_ node: Node, _ transaction: Transaction) throws {
        try #when(executed[node] == log.count)
        log.append(transaction)
        executed[node] += 1
    }

    /// A node that lags behind executes the next entry.
    private mutating func execute(_ node: Node) throws {
        try #when(executed[node] < log.count)
        executed[node] += 1
    }

    /// MCReplicatedLog's `Reduction`: drop the entries every node has executed.
    private mutating func reduce() {
        let counts = Set(executed.values)
        let smallest = #choose(from: counts) { count in counts.allSatisfy { count <= $0 } }
        let kept = (smallest..<log.count).map { log[$0] }
        log = kept
        let before = executed
        executed = TotalMap(keys: nodes) { node in before[node] - smallest }
    }

    @Fair(.each) @TLAName("WriteTx") @Action
    mutating func writeTransaction(@In(\Self.nodes) node: Node, @In(\Self.transactions) transaction: Transaction) throws {
        try write(node, transaction)
    }

    @TLAName("ExecuteTx") @Action mutating func executeTransaction(@In(\Self.nodes) node: Node) throws {
        try execute(node)
    }

    /// MCReplicatedLog's `WriteTx(n, tx) \cdot Reduction`: the write and the reduction are one step.
    @TLAName("WriteTxAndReduction") @Action
    mutating func writeTransactionAndReduce(
        @In(\Self.nodes) node: Node, @In(\Self.transactions) transaction: Transaction
    ) throws {
        try write(node, transaction)
        reduce()
    }

    /// MCReplicatedLog's `ExecuteTx(n) \cdot Reduction`.
    @TLAName("ExecuteTxAndReduction") @Action
    mutating func executeTransactionAndReduce(@In(\Self.nodes) node: Node) throws {
        try execute(node)
        reduce()
    }

    @TLAName("Constraint") @Constraint var boundedLog: Bool {
        log.count < 5 && nodes.allSatisfy { node in log.count - executed[node] < 5 }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        log.allSatisfy { transactions.contains($0) }
            && Set(executed.keys) == nodes && executed.values.allSatisfy { $0 >= 0 }
    }

    @TLAName("Safety") @Invariant var safety: Bool {
        nodes.allSatisfy { node in executed[node] <= log.count }
    }

    /// Again and again, every node has executed the whole log.
    @TLAName("Convergence") @AlwaysEventually var convergence: Bool {
        nodes.allSatisfy { node in executed[node] == log.count }
    }
}
