import SwiftTLA

/// The off-witness source writes the register at level two. Visiting only the
/// reported path would leave the next witness step disabled.
struct CounterexampleReplayProbe: StateMachine {
    enum Snapshot: Int, Hashable, Sendable { case root, side, witness, final, outside }
    enum Action: String, Hashable, Sendable { case fork, advance, escape }
    enum Property: Hashable, CaseIterable, Sendable { case unused }
    enum Failure: Error, Equatable { case outsideFrontier, unexpectedEvaluation, rowFailure }
    enum Mode: Equatable, Sendable { case deadlock, outsideSuccessor, failingRow, constrained }

    let snapshot: Snapshot
    let mode: Mode

    static let formalPropertyNames: [Property: String] = [:]
    static let propertyDisplayNames: [Property: String] = [:]
    static let invariantProperties: [Property] = []
    static let reachabilityProperties: [Property] = []
    static let refinementProperties: [Property] = []
    static let checksDeadlock = true

    func hasSameConfiguration(as other: Self) -> Bool { mode == other.mode }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint() throws -> Bool {
        if snapshot == .outside { throw Failure.outsideFrontier }
        return true
    }
    static var hasActionConstraint: Bool { true }
    func satisfiesActionConstraint(to successor: Self, checking context: inout CheckingContext<Int>) throws -> Bool {
        guard mode == .constrained else { return true }
        if successor.snapshot == .side {
            context.registers = context.level
            return false
        }
        return successor.snapshot != .outside
    }
    func initialCheckingRegisters() throws -> Int { 0 }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] { [] }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] { [] }
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] { [:] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}

    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection {
        guard let token = TLAStateProjection.Token(validating: "node") else { throw Failure.unexpectedEvaluation }
        return try .init(validating: [.init(token: token, value: .int(snapshot.rawValue))])
    }

    func formalCall(for action: Action) throws -> FormalActionCall { .init(name: action.rawValue) }
    func actionCandidates() throws -> [Action] { throw Failure.unexpectedEvaluation }
    func successors() throws -> [(action: Action, machine: Self)] { throw Failure.unexpectedEvaluation }

    func visitValidationOutcomes(checking context: inout CheckingContext<Int>,
        _ visit: (Action, Self) throws -> Bool,
        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool) throws -> Bool {
        func candidate(_ action: Action, _ target: Snapshot) throws -> Bool {
            try visit(action, .init(snapshot: target, mode: mode))
        }
        switch (snapshot, context.level) {
        case (.root, 1):
            guard try candidate(.fork, .side) else { return true }
            if mode == .constrained && context.registers != 1 { throw Failure.unexpectedEvaluation }
            if mode == .failingRow { throw Failure.rowFailure }
            _ = try candidate(.fork, .witness)
            return true
        case (.side, 2):
            context.registers = context.level
            return false
        case (.witness, 2) where context.registers == (mode == .constrained ? 1 : 2):
            _ = try candidate(.advance, .final)
            return true
        case (.final, 3):
            guard mode == .outsideSuccessor || mode == .constrained else { return false }
            _ = try candidate(.escape, .outside)
            return true
        default:
            throw Failure.unexpectedEvaluation
        }
    }
}
