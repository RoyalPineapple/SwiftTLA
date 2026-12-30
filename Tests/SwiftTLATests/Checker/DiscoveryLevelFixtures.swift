import SwiftTLA
import SwiftTLAMacros

/// Delegates moves to the generated machine and checks the level on each invariant observation.
struct DiscoveryLevelProbe: GeneratedModelMachine {
    typealias Machine = ConvergingFrontiers
    typealias Snapshot = Machine.Identity
    typealias Action = ConvergingFrontiers.Action
    enum Property: String, Sendable, CaseIterable { case depth }

    enum Failure: Error {
        case wrongLevel
    }

    let machine: Machine
    static var readsCheckingLevel: Bool { true }
    var snapshot: Snapshot { machine.snapshot }
    func hasSameConfiguration(as other: Self) -> Bool { machine.hasSameConfiguration(as: other.machine) }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { try machine.formalProjection(of: snapshot) }
    func formalCall(for action: Action) throws -> FormalActionCall { try machine.formalCall(for: action) }
    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var formalPropertyNames: [Property: String] { [.depth: "Depth"] }
    static var propertyDisplayNames: [Property: String] { formalPropertyNames }
    static var checksDeadlock: Bool { false }
    func assumptionsHold() throws -> Bool { try machine.assumptionsHold() }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool {
        try machine.satisfiesStateConstraint(reading: query)
    }
    func fairnessConditions() throws -> [(name: String, isStrong: Bool, matches: @Sendable (Action) -> Bool, changes: (@Sendable (Snapshot, Snapshot) throws -> Bool)?)] {
        try machine.fairnessConditions()
    }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] {
        [:]
    }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] {
        let node = machine.node
        let expectedLevel = node == 256 ? 3 : Int.bitWidth - node.leadingZeroBitCount
        guard level == expectedLevel else { throw Failure.wrongLevel }
        return []
    }
    static var invariantProperties: [Property] { [.depth] }
    static var reachabilityProperties: [Property] { [] }
    static var refinementProperties: [Property] { [] }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}

    func actionCandidates() throws -> [Action] { try machine.actionCandidates() }

    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        try machine.visitOutcomes(for: selected, resuming: cursor) { outcome in
            switch outcome {
            case .attempt(let action): return try visit(.attempt(action))
            case .capacityRejected(let action): return try visit(.capacityRejected(action))
            case .step(let move):
                return try visit(.step(.init(action: move.action, successor: .init(machine: move.successor),
                    inside: move.inside, outputs: move.outputs, reply: move.reply,
                    branch: move.branch)))
            }
        }
    }
}
