import SwiftTLA

/// Supplies callback occurrences at the driver's existing machine boundary.
struct ExplorationDriverProbe: StateMachine {
    enum Snapshot: Hashable, Sendable { case root, middle, terminal, outside }
    enum Action: Hashable, Sendable { case advance, reject, finish, returnToRoot }
    enum Property: Hashable, CaseIterable, Sendable { case allowed, reachedTerminal }
    enum Failure: Error { case unexpectedBoundary }

    let snapshot: Snapshot
    let includesReturn: Bool
    var constraintFailureAtMiddle: Int? = nil
    var expansion: (@Sendable (Snapshot) -> Void)? = nil

    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var formalPropertyNames: [Property: String] { [.allowed: "Allowed", .reachedTerminal: "ReachedTerminal"] }
    static var propertyDisplayNames: [Property: String] { formalPropertyNames }
    static var checksDeadlock: Bool { true }
    static var invariantProperties: [Property] { [.allowed] }
    static var reachabilityProperties: [Property] { [.reachedTerminal] }
    static var refinementProperties: [Property] { [] }

    func hasSameConfiguration(as other: Self) -> Bool {
        includesReturn == other.includesReturn && constraintFailureAtMiddle == other.constraintFailureAtMiddle
    }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool {
        if snapshot == .middle, let constraintFailureAtMiddle {
            throw ExplorationError.stateLimitExceeded(constraintFailureAtMiddle)
        }
        return snapshot != .outside
    }

    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] { [:] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}

    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] {
        snapshot == .outside && checking.contains(.allowed) ? [.allowed] : []
    }

    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] {
        snapshot == .terminal && checking.contains(.reachedTerminal) ? [.reachedTerminal] : []
    }

    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        expansion?(snapshot)
        let callbacks: [(Action, Snapshot)]
        switch snapshot {
        case .root:
            callbacks = [(.advance, .middle), (.advance, .middle), (.reject, .outside)]
        case .middle:
            callbacks = includesReturn ? [(.finish, .terminal), (.returnToRoot, .root)] : [(.finish, .terminal)]
        case .terminal:
            callbacks = []
        case .outside:
            throw Failure.unexpectedBoundary
        }
        for (action, target) in callbacks where selected == nil || selected == action {
            guard try visit(.attempt(action)) else { return }
            let successor = Self(snapshot: target, includesReturn: includesReturn,
                                 constraintFailureAtMiddle: constraintFailureAtMiddle, expansion: expansion)
            if try !visit(.step(.init(action: action, successor: successor))) { return }
        }
    }

    func actionCandidates() throws -> [Action] { throw Failure.unexpectedBoundary }
    func successors() throws -> [(action: Action, machine: Self)] { throw Failure.unexpectedBoundary }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { throw Failure.unexpectedBoundary }
    func formalCall(for action: Action) throws -> FormalActionCall { throw Failure.unexpectedBoundary }
}
