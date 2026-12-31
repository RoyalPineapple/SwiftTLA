/// The result of one successful binding. The same value describes a transition
/// whether the consumer inspects it, admits it or records it for replay.
public struct MachineStep<M: StateMachine>: Sendable {
    public let action: M.Action
    public let successor: M
    public let inside: Int?
    public let outputs: [TransitionEffectObservation]
    public let reply: TransitionEffectObservation?
    public let branch: NativeBranchYield?
    // A named step can be visible even when the actor stays put. An owner
    // turn already tests the entire settled value to establish visibility.
    private enum Visibility: Sendable { case explicit(Bool), ownerTurn(Bool) }
    private var visibility: Visibility
    var visible: Bool {
        switch visibility {
        case .explicit(let value), .ownerTurn(let value): value
        }
    }

    func movesActor(from source: M) -> Bool {
        if case .ownerTurn(let moved) = visibility { return moved }
        return SystemScheduling.isMove(changed: source.snapshot != successor.snapshot, said: !outputs.isEmpty)
    }

    mutating func settleOwnerTurn(from source: M) {
        visibility = .ownerTurn(movesActor(from: source))
    }

    // A settled, suspended turn keeps either the full report or just its
    // immutable replay choice. A live yield still borrows its producer.
    enum Binding: Sendable {
        case live(ChoiceScript?, TurnReceipt?)
        case settled(RecordedChoice?)
        case observed(TurnReceipt)
    }
    var binding: Binding
    var sender: ChoiceScript? {
        guard case .live(let choices, _) = binding else { return nil }
        return choices
    }
    mutating func detach() {
        guard case .live(let script, let receipt) = binding else { return }
        binding = receipt.map(Binding.observed) ?? .settled(script?.recorded(inside: inside))
    }
    package var receipt: TurnReceipt? {
        switch binding {
        case .live(_, let receipt): receipt
        case .observed(let receipt): receipt
        case .settled: nil
        }
    }
    public init(action: M.Action, successor: M, inside: Int? = nil,
                outputs: [TransitionEffectObservation] = [], reply: TransitionEffectObservation? = nil,
                branch: NativeBranchYield? = nil, visible: Bool = true, choices: ChoiceScript? = nil) {
        binding = .live(choices, nil)
        self.action = action
        self.successor = successor
        self.inside = inside
        self.outputs = outputs
        self.reply = reply
        self.branch = branch
        visibility = .explicit(visible)
    }
}

public enum MachineOutcome<M: StateMachine>: Sendable {
    case attempt(M.Action)
    case capacityRejected(M.Action)
    case step(MachineStep<M>)
}

/// Identity within a concrete source. The scheduler binds the internal site
/// before projection, including the particular copy in the current layout.
package struct MachineStepKey<M: StateMachine>: Hashable {
    let action: M.Action
    let snapshot: M.Identity
    let inside: Int?
    let outputs: [TransitionEffectObservation]
    let reply: TransitionEffectObservation?

    package init(_ step: MachineStep<M>) {
        action = step.action
        snapshot = step.successor.snapshot
        inside = step.inside
        outputs = step.outputs
        reply = step.reply
    }
}

extension StateMachine {
    public static var readsCheckingLevel: Bool { false }

    /// Deliver each occurrence in operation order. A false result stops the producer.
    public func visitOutcomes(for selected: Action?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        // The script belongs to the operation, including its synchronous handlers.
        // An application visiting the result starts any guest operation independently.
        try visitOutcomes(for: selected, resuming: nil) { outcome in
            guard case .step(var step) = outcome else { return try visit(outcome) }
            step.detach()
            return try visit(.step(step))
        }
    }

    public func visitSuccessors(for action: Action, _ visit: (Self) throws -> Bool) throws -> Bool {
        try visitDistinct(for: action) { try visit($0.successor) }
    }

    /// Streams distinct visible steps in the order the model produces them.
    /// Returning false stops the producer before it attempts another binding.
    public func visitSuccessors(_ visit: (Action, Self) throws -> Bool) throws -> Bool {
        try visitDistinct(for: nil) { try visit($0.action, $0.successor) }
    }

    func visitDistinct(for selected: Action?, _ visit: (MachineStep<Self>) throws -> Bool) throws -> Bool {
        var seen = Set<MachineStepKey<Self>>()
        return try visitVisible(for: selected) { step in
            guard seen.insert(MachineStepKey(step)).inserted else { return true }
            return try visit(step)
        }
    }

    /// Keep equal bindings separate for checks that observe each arrival.
    func visitVisible(for selected: Action?, _ visit: (MachineStep<Self>) throws -> Bool) throws -> Bool {
        var found = false
        _ = try visitOccurrences(for: selected) { step in
            guard step.visible else { return true }
            found = true
            return try visit(step)
        }
        return found
    }

    /// Every successful binding counts towards stopping, even when it is
    /// absent from the public successor list and the sampling draw.
    func visitOccurrences(for selected: Action?, resuming cursor: _AuthoredCursor? = nil,
                          _ visit: (MachineStep<Self>) throws -> Bool) throws -> Bool {
        var found = false
        var callbackFailed = false
        do {
            try visitOutcomes(for: selected, resuming: cursor) { outcome in
                guard case .step(let step) = outcome else { return true }
                found = true
                do { return try visit(step) } catch {
                    callbackFailed = true
                    throw error
                }
            }
        } catch let failure as MachineActionEvaluationFailure<Action> where !callbackFailed {
            throw failure.reason
        }
        return found
    }

    /// The same steps, in the same order as the streaming visitor.
    public func successors() throws -> [(action: Action, machine: Self)] {
        var result: [(action: Action, machine: Self)] = []
        _ = try visitSuccessors { action, machine in
            result.append((action, machine))
            return true
        }
        return result
    }

    public func successors(for action: Action) throws -> [Self] {
        var result: [Self] = []
        _ = try visitSuccessors(for: action) { successor in
            result.append(successor)
            return true
        }
        return result
    }
}
