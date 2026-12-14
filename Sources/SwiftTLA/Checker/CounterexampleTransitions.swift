extension SafetyCounterexample {
    /// The recorded transitions in witness order. The initial snapshot is available separately.
    /// The collection preserves checking evidence, including arrivals that public send cannot reproduce.
    public var transitions: CounterexampleTransitions<Machine> { .init(witness: self) }
}

/// A read-only view over the existing trace. Subscript projects one pair of adjacent snapshots.
public struct CounterexampleTransitions<Machine: StateMachine>: RandomAccessCollection, Sendable {
    public struct Element: Identifiable, Sendable {
        /// The arrival's index in this witness, starting at one. Use within this witness only.
        public let id: Int
        /// The action recorded for this arrival, when present. Replay validates missing actions.
        public let action: Machine.Action?
        public let before: Machine.Snapshot
        public let after: Machine.Snapshot
        /// The recorded arm's location, when available. It says nothing about dispatch uniqueness.
        public let sourceLocation: AuthoredBranchLocation?
        /// Yields attributed to this arrival by the check, including coalesced occurrences.
        public let recordedYields: [NativeBranchYield]
        public let hasCompleteYieldEvidence: Bool
    }

    private let witness: SafetyCounterexample<Machine>

    package init(witness: SafetyCounterexample<Machine>) {
        self.witness = witness
    }

    /// The starting snapshot, when the trace has an initial entry.
    public var initialSnapshot: Machine.Snapshot? { witness.trace.first?.state }

    public var startIndex: Int { Swift.min(1, witness.trace.endIndex) }
    public var endIndex: Int { witness.trace.endIndex }
    public func index(after index: Int) -> Int { witness.trace.index(after: index) }
    public func index(before index: Int) -> Int { witness.trace.index(before: index) }

    public subscript(position: Int) -> Element {
        precondition(position >= startIndex && position < endIndex)
        let arrival = witness.trace[position]
        let evidence = witness.branchEvidence[position]
        return Element(id: position, action: arrival.action, before: witness.trace[position - 1].state, after: arrival.state,
            sourceLocation: witness.branch(at: position), recordedYields: evidence?.yields ?? [],
            hasCompleteYieldEvidence: evidence?.isPartial == false)
    }
}
