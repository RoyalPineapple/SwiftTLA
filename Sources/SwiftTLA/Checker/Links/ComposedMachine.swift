// The checker's machine for a model whose members are all `@Owned`, with its steps taken by the link composer
// (`LinkedComposition`) on the author's struct through the one model protocol (`_LinkedModel`), not by the system
// machine. It is the first piece of `#check` over the composer: the steps are the composer's, and what the protocol
// does not give yet is BORROWED from the holder's system machine, each place marked so. Every BORROWED line is a
// requirement the generated conformance must give before the system machine can go:
//
// - the state's snapshot, formal projection and report text (the machine at the struct's state: `_OwnedHolding.machine`);
// - the inputs at a state, with their arguments (`inputCandidates`), and every action candidate;
// - the action that names a turn (the system machine's inside step whose state is the composer's);
// - claims: invariants, reachables, temporal properties and their names and locations;
// - fairness conditions and groups, constraints, assumptions, views, symmetry facts;
// - trace turns and locations, formal calls, configuration and copy bounds.

/// A model holding only `@Owned` members, checked through the composer. `base` is the system machine at the same state:
/// it answers what the one model protocol cannot yet (BORROWED), and nothing about which steps exist.
@_documentation(visibility: internal)
public struct _ComposedMachine<Spec: SystemSpecification>: StateMachine
where Spec.Model: _LinkedModel, Spec.Model._Input == Spec.Action, Spec.Model._Turn == Int,
      Spec.Configuration == EmptyModelConfiguration {
    public typealias Base = SystemMachine<Spec>
    public typealias Snapshot = Base.Snapshot
    public typealias Action = Base.Action
    public typealias Property = Base.Property
    public typealias CheckingRegisters = Base.CheckingRegisters

    /// BORROWED: the system machine at the state the author's struct holds.
    public let base: Base

    public init(_ base: Base) { self.base = base }

    /// Each start of the system machine, checked through the composer.
    public static func initialMachines() throws -> [Self] {
        try Base.initialMachines(configuration: EmptyModelConfiguration()).map(Self.init)
    }

    public var snapshot: Snapshot { base.snapshot }

    // MARK: The composer's steps

    /// Every step from this state, as the composer takes it on the author's struct.
    func composedSteps(checking context: inout CheckingContext<CheckingRegisters>) throws -> [(action: Action, machine: Self)] {
        let inputs = try base.inputCandidates() // BORROWED: the inputs at this state, with their arguments.
        let composition = LinkedComposition(
            _ComposedValue<Spec>(model: try base._systemModel()), inputs: inputs.map(_ComposedInput<Spec>.init),
            ports: [.leaves])
        var refused: [Int] = []
        return try composition.steps(of: composition.initial, refused: &refused).map { step in
            guard let value = step.to.values[0].base as? _ComposedValue<Spec> else {
                preconditionFailure("The top model's value is the author's struct.")
            }
            let machine = try _OwnedHolding<Spec>.machine(value.model) // BORROWED: the snapshot of the struct's state.
            switch step.kind {
            case .input(let index):
                return (inputs[index], Self(machine))
            case .turn(_, let turn):
                guard let number = turn as? Int else { preconditionFailure("An owned holder's turn is its step number.") }
                // BORROWED: the action that names the turn, from the system machine's step to the same state.
                let named = try base.insideStep(number, checking: &context)
                    .first { $0.machine.snapshot == machine.snapshot }
                guard let named else { throw _ComposedMachineError.unnamedTurn(number) }
                return (named.action, Self(machine))
            case .delivery:
                preconditionFailure("A model holding only owned members has no mailboxes.")
            }
        }
    }

    public func initialCheckingRegisters() throws -> CheckingRegisters { try base.initialCheckingRegisters() }

    public func successors() throws -> [(action: Action, machine: Self)] {
        var context = CheckingContext(registers: try initialCheckingRegisters())
        return try successors(checking: &context)
    }

    public func successors(checking context: inout CheckingContext<CheckingRegisters>) throws -> [(action: Action, machine: Self)] {
        var seen: Set<Transition> = []
        return try composedSteps(checking: &context).filter {
            seen.insert(Transition(action: $0.action, snapshot: $0.machine.snapshot)).inserted
        }
    }

    public func successors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Self] {
        try successors(checking: &context).filter { $0.action == action }.map(\.machine)
    }

    public func visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>,
                                _ visit: (Action, Self) throws -> Bool) throws -> Bool {
        let steps = try successors(checking: &context)
        for step in steps where try !visit(step.action, step.machine) { return true }
        return !steps.isEmpty
    }

    public func visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>,
                                _ visit: (Self) throws -> Bool) throws -> Bool {
        let steps = try successors(for: action, checking: &context)
        for step in steps where try !visit(step) { return true }
        return !steps.isEmpty
    }

    public func visitValidationOutcomes(
        checking context: inout CheckingContext<CheckingRegisters>,
        _ visit: (Action, Self) throws -> Bool,
        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool
    ) throws -> Bool {
        let candidates = try actionCandidates()
        guard !candidates.isEmpty else { return false }
        let groups: Result<[Action: [(action: Action, machine: Self)]], any Error>
        do {
            groups = .success(Dictionary(grouping: try successors(checking: &context), by: \.action))
        } catch {
            groups = .failure(error)
        }
        return try visitValidationCandidates(candidates, visit, onEvaluationFailure: onEvaluationFailure) { action, yield in
            guard let selected = try groups.get()[action] else { return false }
            for step in selected where try !yield(step.machine) { return true }
            return !selected.isEmpty
        }
    }

    public func actionCandidates() throws -> [Action] { try base.actionCandidates() } // BORROWED

    private struct Transition: Hashable {
        let action: Action
        let snapshot: Snapshot
    }

    // MARK: BORROWED from the system machine at the same state

    public func hasSameConfiguration(as other: Self) -> Bool { base.hasSameConfiguration(as: other.base) }
    public func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection {
        try base.formalProjection(of: snapshot)
    }
    public func _visitFormalProjection<Sink: _NativeProjectionSink>(
        of snapshot: Snapshot, into sink: inout Sink
    ) throws -> Bool {
        try base._visitFormalProjection(of: snapshot, into: &sink)
    }
    public func selectedInitialMachine(from formalJSON: TLAJSONStateProjection) throws -> Self? {
        try base.selectedInitialMachine(from: formalJSON).map(Self.init)
    }
    public static var _actionLocations: [String: AuthoredBranchLocation] { Base._actionLocations }
    public func _recordedTurn(_ action: Action?, from before: Snapshot?, to after: Snapshot) throws -> RecordedTurn? {
        try base._recordedTurn(action, from: before, to: after)
    }
    public static var authoredBranchLocations: [Int: AuthoredBranchLocation] { Base.authoredBranchLocations }
    public static var authoredInvariantLocations: [Property: AuthoredBranchLocation] { Base.authoredInvariantLocations }
    public var configurationForReport: String? { base.configurationForReport }
    public var copyBounds: [String: Int] { base.copyBounds }
    public static var wireQueueCapacity: Int? { Base.wireQueueCapacity }
    public func describeEffects(arrivingAt snapshot: Snapshot) throws -> [String] {
        try base.describeEffects(arrivingAt: snapshot)
    }
    public func describeForReport(_ snapshot: Snapshot) throws -> String { try base.describeForReport(snapshot) }
    public func describeFieldsForReport(_ snapshot: Snapshot) throws -> [(name: String, value: String)] {
        try base.describeFieldsForReport(snapshot)
    }
    public func formalCall(for action: Action) throws -> FormalActionCall { try base.formalCall(for: action) }
    public static var formalPropertyNames: [Property: String] { Base.formalPropertyNames }
    public static var propertyDisplayNames: [Property: String] { Base.propertyDisplayNames }
    public static var claimSwiftNames: [Property: String] { Base.claimSwiftNames }
    public static var checksDeadlock: Bool { Base.checksDeadlock }
    public static var hasProcess: Bool { Base.hasProcess }
    public var _hasUnfinishedProcess: Bool { get throws { try base._hasUnfinishedProcess } }
    public static var hasActionConstraint: Bool { Base.hasActionConstraint }
    public static var hasStateConstraintForReport: Bool? { Base.hasStateConstraintForReport }
    public static var stateConstraintNames: [String] { Base.stateConstraintNames }
    public static var actionConstraintNames: [String] { Base.actionConstraintNames }
    public func assumptionsHold() throws -> Bool { try base.assumptionsHold() }
    public func satisfiesStateConstraint() throws -> Bool { try base.satisfiesStateConstraint() }
    public func satisfiesActionConstraint(to successor: Self,
                                          checking context: inout CheckingContext<CheckingRegisters>) throws -> Bool {
        try base.satisfiesActionConstraint(to: successor.base, checking: &context)
    }
    public func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] {
        try base.fairnessConditions()
    }
    public func temporalProperties(
        checking: Set<Property>
    ) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] {
        try base.temporalProperties(checking: checking)
    }
    public func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]] {
        try base.temporalPropertyIds(checking: checking)
    }
    public func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        try base.violatedInvariants(checking: checking, atLevel: level)
    }
    public static var invariantProperties: [Property] { Base.invariantProperties }
    public static var reachabilityProperties: [Property] { Base.reachabilityProperties }
    /// Refinement reads the graph of the machine it checks, which is not the system machine's here: not composed yet.
    public static var refinementProperties: [Property] { [] }
    public func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] {
        try base.matchedReachabilityProperties(checking: checking)
    }
    public func refinementFailures(in graph: inout ReachabilityGraph<Self>,
                                   checking: Set<Property>) throws -> [Property: RefinementFailure<Snapshot, Action>] {
        guard Base.refinementProperties.isEmpty else { throw _ComposedMachineError.refinement }
        return [:]
    }
    public func _checkArrivalEvaluation(checking context: inout CheckingContext<CheckingRegisters>) throws {
        try base._checkArrivalEvaluation(checking: &context)
    }
    public static var _recordsArrivalCheckingRegisters: Bool { Base._recordsArrivalCheckingRegisters }
    public static var _modelDeclarationName: String { Base._modelDeclarationName }
    public static var _compilationIdentity: String { Base._compilationIdentity }
    public static var _viewNames: [String] { Base._viewNames }
    public static var _formalViewNames: [String] { Base._formalViewNames }
    public static var _fairnessGroupNames: [String] { Base._fairnessGroupNames }
    public static var _formalFairnessGroupNames: [String] { Base._formalFairnessGroupNames }
    public func _fairnessGroupConditions(_ group: Int) throws -> [MachineFairnessCondition<Snapshot, Action>] {
        try base._fairnessGroupConditions(group)
    }
    public func _viewProjection(_ view: Int, of snapshot: Snapshot, atLevel level: Int) throws -> TLAStateProjection {
        try base._viewProjection(view, of: snapshot, atLevel: level)
    }
    public func _valueSymmetryFacts() throws -> ValueSymmetryModelFacts<Property> { try base._valueSymmetryFacts() }
}

@_documentation(visibility: internal)
public enum _ComposedMachineError: Error, Equatable {
    /// The composer took a turn the system machine has no step to the same state for: the two disagree.
    case unnamedTurn(Int)
    /// A refinement check of a composed model: not composed yet.
    case refinement
}

/// The author's struct as the composer's value, compared by the state it holds (the struct itself is not `Hashable`).
struct _ComposedValue<Spec: SystemSpecification>: _LinkedModel, Hashable, TLAValueConvertible
where Spec.Model: _LinkedModel, Spec.Model._Input == Spec.Action, Spec.Configuration == EmptyModelConfiguration {
    var model: Spec.Model
    typealias _Turn = Spec.Model._Turn
    typealias _Said = Spec.Model._Said

    func _turns<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) { try model._turns(visit) }
    static var _strong: Bool { Spec.Model._strong }
    static func _sends(_ turn: _Turn) -> LinkSlots { Spec.Model._sends(turn) }
    static func _sends(_ input: _ComposedInput<Spec>) -> LinkSlots { Spec.Model._sends(input.action) }
    static func _port(_ said: _Said) -> Int { Spec.Model._port(said) }
    var _said: [_Said] {
        get { model._said }
        set { model._said = newValue }
    }
    mutating func _take(_ turn: _Turn) -> Bool { model._take(turn) }
    mutating func _apply(_ input: _ComposedInput<Spec>) -> Bool { model._apply(input.action) }

    private var snapshot: SystemSnapshot? { try? _OwnedHolding<Spec>.machine(model).snapshot }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.snapshot == rhs.snapshot }
    func hash(into hasher: inout Hasher) { hasher.combine(snapshot) }
    var tlaValue: TLAValue { .string("\(String(describing: snapshot))") }
    var sourceIssue: SourceModelIssue? { nil }
}

/// An input of the author's struct as the composer tries it.
struct _ComposedInput<Spec: SystemSpecification>: Hashable, Sendable, TLAValueConvertible {
    let action: Spec.Action
    init(_ action: Spec.Action) { self.action = action }
    var tlaValue: TLAValue { .string("\(action)") }
    var sourceIssue: SourceModelIssue? { nil }
}
