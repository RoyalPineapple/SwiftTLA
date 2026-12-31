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
        public let before: Machine.Identity
        public let after: Machine.Identity
        /// The recorded arm's location, when available. It says nothing about dispatch uniqueness.
        public let sourceLocation: AuthoredBranchLocation?
        /// Yields attributed to this arrival by the check.
        public let recordedYields: [NativeBranchYield]
        public let hasCompleteYieldEvidence: Bool
    }

    private let witness: SafetyCounterexample<Machine>

    package init(witness: SafetyCounterexample<Machine>) {
        self.witness = witness
    }

    /// The starting snapshot, when the trace has an initial entry.
    public var initialSnapshot: Machine.Identity? { endIndex > 0 ? witness.entry(at: 0).state : nil }

    public var startIndex: Int { Swift.min(1, endIndex) }
    public var endIndex: Int { witness.sampledTrace?.count ?? witness.trace.count }
    public func index(after index: Int) -> Int { index + 1 }
    public func index(before index: Int) -> Int { index - 1 }

    public subscript(position: Int) -> Element {
        precondition(position >= startIndex && position < endIndex)
        let arrival = witness.entry(at: position)
        let evidence = witness.branchEvidence[position]
        return Element(id: position, action: arrival.action, before: witness.entry(at: position - 1).state, after: arrival.state,
            sourceLocation: witness.branch(at: position), recordedYields: evidence?.yields ?? [],
            hasCompleteYieldEvidence: evidence?.isPartial == false)
    }
}

/// A turn of a composed model. Only the chosen path is recorded.
public struct RecordedTurn: Codable, Equatable, Sendable {
    public struct Move: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case parent, member, handler, delivery }
        public let kind: Kind
        public let path: String
        public let action: String
        public let location: AuthoredBranchLocation?
        /// The member output that invoked this handler, including outputs handled inline.
        public internal(set) var output: Message?
    }

    public struct Message: Codable, Equatable, Sendable {
        public let sender: String
        public let receiver: String
        public let effect: String
        public let arguments: [TLAValue]
        public internal(set) var address: LinkedReturnAddress?
        /// The message as Swift writes it: `call(number: 2, item: blt)`. A report prints this; `arguments` holds the
        /// checked values.
        public let text: String

        /// The checked values identify a message. Its text is for a reader.
        public static func == (left: Self, right: Self) -> Bool {
            left.sender == right.sender && left.receiver == right.receiver && left.effect == right.effect
                && left.arguments == right.arguments && left.address == right.address
        }
    }

    public struct Events: Codable, Equatable, Sendable {
        public internal(set) var moves: [Move] = []
        public internal(set) var queued: [Message] = []
        public internal(set) var delivered: [Message] = []
        public internal(set) var pending: [Message] = []
    }

    public let events: Events
    // The check runs in another process. Keep the grounded call and projected values separate from display text.
    package let call: FormalActionCall?
    package let state: [Field]
    package let configuration: [Field]?
    package var choice: RecordedChoice?
    package var inside: Int?
    package var emitted: [Message]?
    package var reply: Message?

    package struct Field: Codable, Equatable, Sendable {
        package let name: String
        package let value: TLAValue

        init(_ entry: TLAStateProjection.Entry) {
            name = entry.token.description
            value = entry.value
        }
    }
}
