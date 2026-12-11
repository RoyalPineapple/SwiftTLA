import SwiftTLA

struct CollidingReachabilityMachine: StateMachine {
    struct Snapshot: Hashable, Sendable {
        let base: ReachabilityExportModel.Machine.Snapshot

        func hash(into hasher: inout Hasher) { hasher.combine(0) }
    }

    typealias Action = ReachabilityExportModel.Action
    typealias Property = ReachabilityExportModel.Machine.Property
    typealias CheckingRegisters = ReachabilityExportModel.Machine.CheckingRegisters

    let base: ReachabilityExportModel.Machine

    var snapshot: Snapshot { Snapshot(base: base.snapshot) }
    func hasSameConfiguration(as other: Self) -> Bool { base.hasSameConfiguration(as: other.base) }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection {
        try base.formalProjection(of: snapshot.base)
    }
    func formalCall(for action: Action) throws -> FormalActionCall { try base.formalCall(for: action) }
    static var formalPropertyNames: [Property: String] { ReachabilityExportModel.Machine.formalPropertyNames }
    static var propertyDisplayNames: [Property: String] { ReachabilityExportModel.Machine.propertyDisplayNames }
    static var checksDeadlock: Bool { ReachabilityExportModel.Machine.checksDeadlock }
    func assumptionsHold() throws -> Bool { try base.assumptionsHold() }
    func satisfiesStateConstraint() throws -> Bool { try base.satisfiesStateConstraint() }
    func fairnessConditions() throws -> [(name: String, isStrong: Bool, matches: @Sendable (Action) -> Bool,
        changes: (@Sendable (Snapshot, Snapshot) throws -> Bool)?)] { [] }
    func temporalProperties(checking: Set<Property>) throws
        -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] { [:] }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        try base.violatedInvariants(checking: checking, atLevel: level)
    }
    static var invariantProperties: [Property] { ReachabilityExportModel.Machine.invariantProperties }
    static var reachabilityProperties: [Property] { ReachabilityExportModel.Machine.reachabilityProperties }
    static var refinementProperties: [Property] { ReachabilityExportModel.Machine.refinementProperties }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] {
        try base.matchedReachabilityProperties(checking: checking)
    }
    func refinementFailures(in graph: inout ReachabilityGraph<Self>, checking: Set<Property>) throws
        -> [Property: RefinementFailure<Snapshot, Action>] { [:] }
    func validationRefinementFailures(in graph: inout MachineValidationGraph<Self>, checking: Set<Property>) throws
        -> [Property: RefinementFailure<Snapshot, Action>] { [:] }
    func successors() throws -> [(action: Action, machine: Self)] {
        try base.successors().map { ($0.action, Self(base: $0.machine)) }
    }
    func initialCheckingRegisters() throws -> CheckingRegisters { try base.initialCheckingRegisters() }
    func actionCandidates() throws -> [Action] { try base.actionCandidates() }
    func visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>,
                         _ visit: (Self) throws -> Bool) throws -> Bool {
        try base.visitSuccessors(for: action, checking: &context) { machine in
            try visit(Self(base: machine))
        }
    }
    func successors(checking context: inout CheckingContext<CheckingRegisters>) throws
        -> [(action: Action, machine: Self)] {
        try base.successors(checking: &context).map { ($0.action, Self(base: $0.machine)) }
    }
    func visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>,
                         _ visit: (Action, Self) throws -> Bool) throws -> Bool {
        try base.visitSuccessors(checking: &context) { action, machine in
            try visit(action, Self(base: machine))
        }
    }
}

/// An evaluated VIEW whose value is one integer.
struct EvaluatedIntegerView: _NativeFormalValue {
    let value: Int

    func _visitFormalValue<Sink: _NativeProjectionSink>(into sink: inout Sink) throws {
        try sink.integer(value)
    }
}
