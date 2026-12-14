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
    func satisfiesStateConstraint() throws -> Bool {
        if snapshot == .middle, let constraintFailureAtMiddle {
            throw ExplorationError.stateLimitExceeded(constraintFailureAtMiddle)
        }
        return snapshot != .outside
    }
    func initialCheckingRegisters() throws {}
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] { [:] }
    func refinementFailures(in graph: inout ReachabilityGraph<Self>, checking: Set<Property>) throws
        -> [Property: RefinementFailure<Snapshot, Action>] { [:] }

    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        snapshot == .outside && checking.contains(.allowed) ? [.allowed] : []
    }

    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] {
        snapshot == .terminal && checking.contains(.reachedTerminal) ? [.reachedTerminal] : []
    }

    func visitValidationOutcomes(checking context: inout CheckingContext<Void>,
        _ visit: (Action, Self) throws -> Bool,
        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool) throws -> Bool {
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
        for (action, target) in callbacks {
            let successor = Self(snapshot: target, includesReturn: includesReturn,
                                 constraintFailureAtMiddle: constraintFailureAtMiddle, expansion: expansion)
            if try !visit(action, successor) { break }
        }
        return !callbacks.isEmpty
    }

    func actionCandidates() throws -> [Action] { throw Failure.unexpectedBoundary }
    func successors() throws -> [(action: Action, machine: Self)] { throw Failure.unexpectedBoundary }
    func visitSuccessors(checking context: inout CheckingContext<Void>,
        _ visit: (Action, Self) throws -> Bool) throws -> Bool { throw Failure.unexpectedBoundary }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { throw Failure.unexpectedBoundary }
    func formalCall(for action: Action) throws -> FormalActionCall { throw Failure.unexpectedBoundary }
}
