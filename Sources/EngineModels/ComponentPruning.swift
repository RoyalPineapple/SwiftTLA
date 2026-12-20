import SwiftTLA
import SwiftTLAMacros

/// Coordinates the search for groups of states that can support fair behavior.
///
/// ## Why this matters
///
/// A strongly connected component (SCC) is a group of graph nodes where every node can reach every other node through the graph.
/// A path inside such a group can make a closed walk. Repeating the walk gives an infinite behavior.
/// A fairness condition can rule out all behaviors inside some groups of states.
///
/// Strong fairness requires an action to occur eventually if it becomes enabled infinitely often.
/// If a component never takes that action, a fair behavior inside it must avoid every state that enables the action.
/// The remaining states can split into smaller SCCs. The checker must repeat the analysis on the smaller groups.
///
/// ## Inputs and protocol
///
/// `LivenessChecker.swift` holds the actual sets of states. It uses `StronglyConnectedComponents` to partition a set and `FairComponentVerdict` to classify each component.
/// `ComponentPruning` controls the order of those requests. The driver supplies numbers for the size of the partition, the verdict of each component, and the number of remaining nodes.
///
/// `nodeCount` is the number of states in the first request. `requested` is the size of the next set that needs partitioning.
/// The driver keeps a stack of partition results. The model keeps corresponding stacks of numbers in `budget`, `pending` and `position`.
/// Each stack entry describes the number of nodes still available, the number of components still to classify, and the zero-based index of the next component.
///
/// 1. `partitioned` accepts the number of components in a partition. A nonempty partition adds a stack entry.
/// 2. `advance` selects the next component or removes a completed partition from the stack.
/// 3. `classify` accepts `.fair`, `.unfair` or `.reducible` and records whether the current component belongs in the fair list.
/// 4. A nonempty reduction requests another partition. This request runs before the next component in the parent partition.
/// 5. The search resumes suspended partitions in order and ends when the stack has no entries.
///
/// The original component appears in the rejected list when it is reducible. The model checks its smaller remainder separately before completing the parent search.
/// This preserves the order of the former recursive traversal without requiring recursive Swift calls in the driver.
///
/// ## What the model checks
///
/// Each suspended frame must account for its remaining components and their node budget. A classified component consumes at least one node.
/// A reduction must contain fewer nodes than the component that produced it. The sum of pending work and completed classifications stays within `nodeCount`.
/// The final state has no pending components, and `terminates` requires that the depth-first orchestration finishes under `@Fair`.
/// The SCC and fairness results are observations from their separate checked engines. Their concrete graph contents remain in the driver.
@Fair
@TLAModel
package struct ComponentPruning {
    package enum Phase: String, CaseIterable, Sendable {
        case partition, advance, component, done
    }
    package enum Verdict: String, CaseIterable, Sendable {
        case fair, unfair, reducible
    }

    package let nodeCount: Int
    private(set) package var phase: Phase = .partition
    private(set) package var requested: Int
    /// Partition sizes still to classify, number of components still to classify, and their next indexes by depth.
    private(set) package var budget: [Int] = []
    private(set) package var pending: [Int] = []
    private(set) package var position: [Int] = []
    /// Original component count of each live frame; pending count plus cursor must equal it.
    private(set) package var partitionCounts: [Int] = []
    private(set) package var lastVerdict: Verdict = .unfair
    private(set) package var lastRemaining: Int = 0
    private(set) package var reductionPending: Bool = false
    private(set) package var classified: Int = 0
    private(set) package var accepted: Bool = false
    private(set) package var fairCount: Int = 0
    private(set) package var rejectedCount: Int = 0

    init(nodeCount: Int) {
        self.nodeCount = nodeCount
        requested = nodeCount
    }

    var nodeBounds: ClosedRange<Int> { 0...nodeCount }
    @Assumption var validNodes: Bool { nodeCount >= 0 }

    @Action mutating func partitioned(@In(\Self.nodeBounds) count: Int) throws {
        try #when(phase == .partition && count <= requested && (count == 0) == (requested == 0))
        if count > 0 {
            budget.append(requested)
            pending.append(count)
            position.append(0)
            partitionCounts.append(count)
        }
        reductionPending = false
        requested = 0
        phase = .advance
    }

    @Action mutating func advance() throws {
        try #when(phase == .advance)
        if pending.isEmpty {
            phase = .done
        } else if pending[pending.count - 1] == 0 {
            budget = Array(budget.dropLast())
            pending = Array(pending.dropLast())
            position = Array(position.dropLast())
            partitionCounts = Array(partitionCounts.dropLast())
        } else {
            phase = .component
        }
    }

    @Action mutating func classify(@In(\Self.nodeBounds) size: Int, verdict: Verdict, @In(\Self.nodeBounds) remaining: Int) throws {
        try #when(phase == .component)
        let last = pending.count - 1
        try #when(size > 0 && size <= budget[last] - pending[last] + 1
            && (pending[last] != 1 || size == budget[last]))
        try #when(verdict == .reducible ? remaining < size : remaining == 0)
        budget[last] -= size
        pending[last] -= 1
        position[last] += 1
        lastVerdict = verdict
        lastRemaining = remaining
        reductionPending = verdict == .reducible && remaining > 0
        classified += 1
        accepted = verdict == .fair
        if accepted {
            fairCount += 1
        } else {
            rejectedCount += 1
        }
        if verdict == .reducible && remaining > 0 {
            requested = remaining
            phase = .partition
        } else {
            phase = .advance
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(phase == .done) }

    func mass(from depth: Int) -> Int {
        depth == budget.count ? 0 : budget[depth] + mass(from: depth + 1)
    }

    @Invariant var framesAreConsistent: Bool {
        budget.count == pending.count && budget.count == position.count && budget.count == partitionCounts.count
            && (0..<pending.count).allSatisfy { depth in
                budget[depth] >= pending[depth] && pending[depth] >= 0 && position[depth] >= 0
                    && pending[depth] + position[depth] == partitionCounts[depth]
                    && (pending[depth] != 0 || budget[depth] == 0)
            }
            && (phase != .component || (!pending.isEmpty && pending[pending.count - 1] > 0))
            && (phase == .partition || requested == 0)
    }

    /// The last supplied verdict decides which result list gets the component, and a nonempty strict reduction
    /// must request a new partition before the suspended frame may advance.
    @Invariant var classificationMatchesObservation: Bool {
        accepted == (lastVerdict == .fair) && classified == fairCount + rejectedCount
            && reductionPending == (phase == .partition && classified > 0)
            && (!reductionPending || (lastVerdict == .reducible && lastRemaining == requested && requested > 0))
    }

    /// Every classified component consumes at least one node, regardless of whether it is reduced. Suspended
    /// partitions and the current request count only unclassified nodes, so the total work is bounded.
    @Invariant var classificationsConsumeNodes: Bool {
        requested >= 0 && fairCount >= 0 && rejectedCount >= 0
            && mass(from: 0) + requested + fairCount + rejectedCount <= nodeCount
    }

    @Invariant var finishedHasNoPendingComponents: Bool { phase != .done || (budget.isEmpty && requested == 0) }
    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
