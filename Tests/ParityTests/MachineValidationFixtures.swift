import SwiftTLA

struct CollidingReachabilityMachine: StateMachine {
    struct Snapshot: Hashable, Sendable {
        let base: ReachabilityExportModel

        func hash(into hasher: inout Hasher) { hasher.combine(0) }
    }

    typealias Action = ReachabilityExportModel.Action
    typealias Property = ReachabilityExportModel.Property


    let base: ReachabilityExportModel

    var snapshot: Snapshot { Snapshot(base: base.snapshot) }
    func hasSameConfiguration(as other: Self) -> Bool { base.hasSameConfiguration(as: other.base) }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection {
        try base.formalProjection(of: snapshot.base)
    }
    func formalCall(for action: Action) throws -> FormalActionCall { try base.formalCall(for: action) }
    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var formalPropertyNames: [Property: String] { ReachabilityExportModel.formalPropertyNames }
    static var propertyDisplayNames: [Property: String] { ReachabilityExportModel.propertyDisplayNames }
    static var checksDeadlock: Bool { ReachabilityExportModel.checksDeadlock }
    func assumptionsHold() throws -> Bool { try base.assumptionsHold() }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool {
        try base.satisfiesStateConstraint(reading: query)
    }
    func fairnessConditions() throws -> [(name: String, isStrong: Bool, matches: @Sendable (Action) -> Bool,
        changes: (@Sendable (Snapshot, Snapshot) throws -> Bool)?)] { [] }
    func temporalProperties(checking: Set<Property>) throws
        -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] { [:] }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] {
        try base.violatedInvariants(checking: checking, atLevel: level, reading: query)
    }
    static var invariantProperties: [Property] { ReachabilityExportModel.invariantProperties }
    static var reachabilityProperties: [Property] { ReachabilityExportModel.reachabilityProperties }
    static var refinementProperties: [Property] { ReachabilityExportModel.refinementProperties }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] {
        try base.matchedReachabilityProperties(checking: checking, reading: query)
    }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func successors() throws -> [(action: Action, machine: Self)] {
        try base.successors().map { ($0.action, Self(base: $0.machine)) }
    }

    func actionCandidates() throws -> [Action] { try base.actionCandidates() }
    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        try base.visitOutcomes(for: selected, resuming: cursor) { outcome in
            switch outcome {
            case .attempt(let action): return try visit(.attempt(action))
            case .capacityRejected(let action): return try visit(.capacityRejected(action))
            case .step(let move):
                return try visit(.step(.init(action: move.action, successor: .init(base: move.successor),
                    inside: move.inside, outputs: move.outputs, reply: move.reply,
                    branch: move.branch)))
            }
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
