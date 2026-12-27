public typealias MachineFairnessCondition<State, Action> = (
    name: String, isStrong: Bool, matches: @Sendable (Action) -> Bool,
    changes: (@Sendable (State, State) throws -> Bool)?
)

/// Generated transition semantics shared by application execution and exploration.
public protocol StateMachine: Sendable {
    associatedtype Snapshot: Hashable, Sendable
    associatedtype Action: Hashable, Sendable
    associatedtype Property: Hashable, CaseIterable, Sendable
    associatedtype CheckingRegisters: Sendable

    /// Complete execution state, including compiler-owned control state.
    var snapshot: Snapshot { get }
    func hasSameConfiguration(as other: Self) -> Bool
    /// Explicit conversions used by independent validation and export.
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection
    /// Returns false when capture should use the ordinary validated projection.
    @_documentation(visibility: internal)
    func _visitFormalProjection<Sink: _NativeProjectionSink>(of snapshot: Snapshot, into sink: inout Sink) throws -> Bool
    /// Reconstructs an independently sampled initial state at the formal JSON boundary.
    func selectedInitialMachine(from formalJSON: TLAJSONStateProjection) throws -> Self?
    @_documentation(visibility: internal)
    static var _actionLocations: [String: AuthoredBranchLocation] { get }
    @_documentation(visibility: internal)
    func _recordedConfiguration() throws -> TLAStateProjection?
    @_documentation(visibility: internal)
    func _recordedAction(_ call: FormalActionCall) throws -> Action?
    @_documentation(visibility: internal)
    func _recordedTurn(_ action: Action?, from before: Snapshot?, to after: Snapshot) throws -> RecordedTurn?
    static var authoredBranchLocations: [Int: AuthoredBranchLocation] { get }
    /// Build-time declaration ranges for authored invariants that have source metadata.
    static var authoredInvariantLocations: [Property: AuthoredBranchLocation] { get }
    var configurationForReport: String? { get }
    /// The bound a check put on each of the model's dictionary members, by name: `["devices": 3]`. Empty for a model
    /// without one.
    var copyBounds: [String: Int] { get }
    /// The largest capacity of a wire of a model with wires, which bounds every queue. Nil without a wire.
    static var wireQueueCapacity: Int? { get }
    func describeEffects(arrivingAt snapshot: Snapshot) throws -> [String]
    func describeForReport(_ snapshot: Snapshot) throws -> String
    /// The state at `snapshot` field by field, as a check report shows it: each field's name and its value as Swift
    /// prints it, in the order of `describeForReport`.
    func describeFieldsForReport(_ snapshot: Snapshot) throws -> [(name: String, value: String)]
    func formalCall(for action: Action) throws -> FormalActionCall
    static var formalPropertyNames: [Property: String] { get }
    static var propertyDisplayNames: [Property: String] { get }
    /// The Swift name of each claim the author wrote as a property or method of the model: `noDoubleSale`, and
    /// `phone.paired` for a claim of a member. `#check` selects claims and names them by it. Empty when the machine
    /// names none.
    static var claimSwiftNames: [Property: String] { get }
    static var checksDeadlock: Bool { get }
    /// Whether the model contains a `@Process`, directly or in a member.
    static var hasProcess: Bool { get }
    /// Whether any process in the current state has yet to finish, including processes in nested members.
    @_documentation(visibility: internal)
    var _hasUnfinishedProcess: Bool { get throws }
    static var hasActionConstraint: Bool { get }
    static var hasStateConstraintForReport: Bool? { get }
    /// The names of the model's `@Constraint` properties, in source order. Empty when the machine names none.
    static var stateConstraintNames: [String] { get }
    /// The names of the model's `@ActionConstraint` methods, in source order. Empty when the machine names none.
    static var actionConstraintNames: [String] { get }
    func assumptionsHold() throws -> Bool
    func satisfiesStateConstraint() throws -> Bool
    func satisfiesActionConstraint(to successor: Self,
        checking context: inout CheckingContext<CheckingRegisters>) throws -> Bool
    /// A nil change predicate selects `_moves`.
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>]
    /// Whether a step from `before` to `after` is a move for fairness: it changes the state other than the requests
    /// each turn clears first, or it makes a request. A step that only clears the requests of the step before changes
    /// nothing (the export's `moves`). By default, any change of the snapshot.
    @_documentation(visibility: internal)
    static func _moves(from before: Snapshot, to after: Snapshot) -> Bool
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>]
    /// For a claim made once for each id, each id as a report shows it, in the order of the claim's conjunction.
    func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]]
    /// `level` is the behavior length: 1 for an initial state, then one per transition.
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property]
    static var invariantProperties: [Property] { get }
    static var reachabilityProperties: [Property] { get }
    static var refinementProperties: [Property] { get }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property]
    /// Hands each selected refinement claim to `visitor`, which checks it.
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws
    func successors() throws -> [(action: Action, machine: Self)]
    /// Finds a successor of an application action by its complete execution snapshot.
    func successor(for action: Action, matching target: Snapshot) throws -> Self?
    /// Grounded action invocations, including disabled ones, in generated order.
    func actionCandidates() throws -> [Action]
    func initialCheckingRegisters() throws -> CheckingRegisters
    /// Streams generated candidates of one action; false stops after that candidate.
    func visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>,
                         _ visit: (Self) throws -> Bool) throws -> Bool
    func successors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Self]
    func successors(checking context: inout CheckingContext<CheckingRegisters>) throws -> [(action: Action, machine: Self)]
    /// Visits generated transitions in order. Returning false stops after that transition.
    /// The result reports whether any transition was enabled.
    func visitSuccessors(
        checking context: inout CheckingContext<CheckingRegisters>,
        _ visit: (Action, Self) throws -> Bool
    ) throws -> Bool
    /// Visits successes and model failures without discarding later actions. Execution limits throw.
    func visitValidationOutcomes(
        checking context: inout CheckingContext<CheckingRegisters>,
        _ visit: (Action, Self) throws -> Bool,
        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool
    ) throws -> Bool
    /// A compiler-owned validity check for actions at a probed arrival. This does not
    /// visit through the traversal's checking context or deliver application effects.
    @_documentation(visibility: internal)
    func _checkArrivalEvaluation(checking context: inout CheckingContext<CheckingRegisters>) throws
    @_documentation(visibility: internal)
    static var _recordsArrivalCheckingRegisters: Bool { get }
    /// The model's declaration name and the identity of its compiled program, as the TLA+ export names them.
    @_documentation(visibility: internal)
    static var _modelDeclarationName: String { get }
    @_documentation(visibility: internal)
    static var _compilationIdentity: String { get }
    /// The names of the model's `@StateView` properties. A view's position in this list selects it.
    @_documentation(visibility: internal)
    static var _viewNames: [String] { get }
    /// The matching TLA+ operators, in the same order as the Swift properties.
    @_documentation(visibility: internal)
    static var _formalViewNames: [String] { get }
    /// The names of the model's `@Fairness` groups. A group's position in this list selects it.
    @_documentation(visibility: internal)
    static var _fairnessGroupNames: [String] { get }
    @_documentation(visibility: internal)
    static var _formalFairnessGroupNames: [String] { get }
    @_documentation(visibility: internal)
    func _fairnessGroupConditions(_ group: Int) throws -> [MachineFairnessCondition<Snapshot, Action>]
    /// Hands the view at `view` to `visitor`: what makes two states the same under it, and how to show that value.
    @_documentation(visibility: internal)
    static func _visitView(_ view: Int, _ visitor: some _ViewVisitor<Self>) throws
    /// The view's value at `snapshot`, as the TLA+ export writes it.
    @_documentation(visibility: internal)
    func _viewProjection(_ view: Int, of snapshot: Snapshot, atLevel level: Int) throws -> TLAStateProjection
    /// What the compiler proved about swapping the cases of the model's plain enums, read with this machine's
    /// configuration.
    @_documentation(visibility: internal)
    func _valueSymmetryFacts() throws -> ValueSymmetryModelFacts<Property>
}

/// Takes a model's `@StateView`. The model reads the view's value from a state; the checker decides what to do with it.
public protocol _ViewVisitor<Machine>: AnyObject {
    associatedtype Machine: StateMachine
    /// `identity` gives the view's value of a state at a checking level; equal values are the same state. `project`
    /// writes a value as TLA+.
    func visit<Identity: Hashable & Sendable>(identity: (Machine, Int) throws -> Identity,
                                              project: (Identity) throws -> ValidationCaptureIdentity) throws
}

/// Takes a model's refinement claims one at a time. The model names the abstract machine, its starts and the mapping;
/// the checker decides what holds.
public protocol _RefinementVisitor<Machine>: AnyObject {
    associatedtype Machine: StateMachine
    func visit<Abstract: StateMachine>(_ property: Machine.Property, initialMachines: [Abstract],
                                       abstractBehavior: ModelBehavior,
                                       mapping: (Machine.Snapshot) throws -> Abstract) throws
}

extension StateMachine {
    @_documentation(visibility: internal)
    public static func _moves(from before: Snapshot, to after: Snapshot) -> Bool { before != after }

    /// A machine the compiler wrote no facts for swaps nothing.
    @_documentation(visibility: internal)
    public func _valueSymmetryFacts() throws -> ValueSymmetryModelFacts<Property> { .unknown }

    /// A machine whose claims are each made once.
    public func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]] { [:] }

    @_documentation(visibility: internal)
    public func _checkArrivalEvaluation(checking context: inout CheckingContext<CheckingRegisters>) throws {}

    @_documentation(visibility: internal)
    public static var _recordsArrivalCheckingRegisters: Bool { false }

    public static var wireQueueCapacity: Int? { nil }
    public static var hasProcess: Bool { false }
    @_documentation(visibility: internal)
    public var _hasUnfinishedProcess: Bool { get throws { Self.hasProcess } }

    @_documentation(visibility: internal)
    public static var _checksStopping: Bool { SystemScheduling.checksStopping(hasProcess: hasProcess) }

    @_documentation(visibility: internal)
    public func _isStopped(hasSuccessor: Bool) throws -> Bool {
        let unfinished = hasSuccessor ? false : try _hasUnfinishedProcess
        return SystemScheduling.isStopped(hasSuccessor: hasSuccessor, hasProcess: Self.hasProcess,
                                          unfinishedProcess: unfinished)
    }
    public func describeEffects(arrivingAt snapshot: Snapshot) throws -> [String] { [] }
    public static var _actionLocations: [String: AuthoredBranchLocation] { [:] }

    public func _recordedConfiguration() throws -> TLAStateProjection? { nil }
    public func _recordedAction(_ call: FormalActionCall) throws -> Action? { nil }
    public func _recordedTurn(_ action: Action?, from before: Snapshot?, to after: Snapshot) throws -> RecordedTurn? { nil }

    public static var authoredBranchLocations: [Int: AuthoredBranchLocation] { [:] }
    public static var authoredInvariantLocations: [Property: AuthoredBranchLocation] { [:] }
    public static var stateConstraintNames: [String] { [] }
    public static var actionConstraintNames: [String] { [] }
    public static var claimSwiftNames: [Property: String] { [:] }

    @_documentation(visibility: internal)
    public static var _modelDeclarationName: String { String(describing: Self.self) }
    @_documentation(visibility: internal)
    public static var _compilationIdentity: String { "" }
    @_documentation(visibility: internal)
    public static var _viewNames: [String] { [] }
    @_documentation(visibility: internal)
    public static var _formalViewNames: [String] { _viewNames }
    @_documentation(visibility: internal)
    public static var _fairnessGroupNames: [String] { [] }
    @_documentation(visibility: internal)
    public static var _formalFairnessGroupNames: [String] { _fairnessGroupNames }
    @_documentation(visibility: internal)
    public func _fairnessGroupConditions(_ group: Int) throws -> [MachineFairnessCondition<Snapshot, Action>] {
        throw ExplorationError.configurationMismatch
    }
    @_documentation(visibility: internal)
    public static func _visitView(_ view: Int, _ visitor: some _ViewVisitor<Self>) throws {
        throw ExplorationError.configurationMismatch
    }
    @_documentation(visibility: internal)
    public func _viewProjection(_ view: Int, of snapshot: Snapshot, atLevel level: Int) throws -> TLAStateProjection {
        throw ExplorationError.configurationMismatch
    }

    /// A machine that does not name its fields shows its whole state as one field, `state`.
    public func describeFieldsForReport(_ snapshot: Snapshot) throws -> [(name: String, value: String)] {
        [(name: "state", value: try describeForReport(snapshot))]
    }

    @_documentation(visibility: internal)
    public func _visitFormalProjection<Sink: _NativeProjectionSink>(of snapshot: Snapshot, into sink: inout Sink) throws -> Bool { false }
}

/// A model `#check` can check: a model of its own (`ModelDefinition`) or a model with members (`SystemMemberModel`).
/// Its machine is the one the checker explores.
public protocol CheckableModel {
    associatedtype Machine: StateMachine
    @_documentation(visibility: internal)
    static var _swiftTLAGateRecorded: Bool { get }
    @_documentation(visibility: internal)
    static var _swiftTLAGeneratedSwift: (digest: String, build: String, owned: [Any.Type])? { get }
    @_documentation(visibility: internal)
    static var _swiftTLADeclaration: (name: String, digest: String)? { get }
    /// What the SwiftTLAGate plugin's reading of the whole module proved about swapping the model's values. The macro
    /// sees one declaration, so a model that names a type declared elsewhere gets its facts from here.
    @_documentation(visibility: internal)
    static var _swiftTLAValueSymmetry: ValueSymmetryRecord? { get }
    /// Why the model has no check of its own: an action takes a value only its holder sends.
    @_documentation(visibility: internal)
    static var _swiftTLASentByHolder: String? { get }
}

extension CheckableModel {
    public static var _swiftTLAGateRecorded: Bool { false }
    public static var _swiftTLAGeneratedSwift: (digest: String, build: String, owned: [Any.Type])? { nil }
    public static var _swiftTLADeclaration: (name: String, digest: String)? { nil }
    public static var _swiftTLAValueSymmetry: ValueSymmetryRecord? { nil }
    public static var _swiftTLASentByHolder: String? { nil }
}

/// The plugin extends this type with a property named for the model's module. An
/// unrecorded module has no such property, even if it imports a recorded target for testing.
@_documentation(visibility: internal)
@dynamicMemberLookup
public struct SwiftTLAGateRecord: Sendable {
    public init() {}
    public subscript(dynamicMember module: String) -> [String] { [] }
    public subscript(dynamicMember module: String) -> [String: ValueSymmetryRecord] { [:] }
    /// The most each own action of a model can send on each link, by record key, action and link.
    public subscript(dynamicMember module: String) -> [String: [String: [String: Int]]] { [:] }
    /// A model the macro could not read alone asks for the plugin's word that it judged the model. Without the plugin no
    /// read has judged it, so it does not build.
    @available(*, unavailable, message: """
        The macro cannot judge this model alone: it holds members or uses a type from another file.
        Add `plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]` to this target, so the gate reads the whole module.
        """)
    public static subscript(dynamicMember model: String) -> Bool { false }
}

/// A known gate gap's stand-in count of what an owned member sends on a link its holder gives it: the compiler can't
/// name it alone, so the model stops rather than reserve too little room. Moving the model to a target the gate
/// plugin reads gives it a count.
@_documentation(visibility: internal)
// swiftlint:disable:next unavailable_function
public func _noStandInCount(_ action: String) -> Int {
    preconditionFailure("No gate counted the sends of `\(action)`, and its stand-in count depends on another model's.")
}

/// What own step `action` sends on each link, as the gate counted it (`_swiftTLAMostSends`), by the link's property name.
/// The gate writes a count for every own step of a model with links, zero included, so a step it did not count stops
/// the program: a missing count must never reserve no room.
@_documentation(visibility: internal)
public func _gateMostSends(_ table: [String: [String: Int]], _ action: String) -> [String: Int] {
    guard let sends = table[action] else {
        preconditionFailure("The gate counted no sends for `\(action)`: build the model's target with the SwiftTLAGate plugin.")
    }
    return sends
}

/// The most own step `action` sends on `link`, as the gate counted it (`_gateMostSends`).
@_documentation(visibility: internal)
public func _gateMostSends(_ table: [String: [String: Int]], _ action: String, on link: String) -> Int {
    guard let count = _gateMostSends(table, action)[link] else {
        preconditionFailure("The gate counted no sends of `\(action)` on `\(link)`.")
    }
    return count
}

/// The public types chosen by an executable model declaration.
public protocol ModelDefinition: CheckableModel, Sendable where Machine: GeneratedModelMachine, Machine.State == State,
    Machine.Action == Action, Machine.Configuration == Configuration, Machine.Effects == Effects {
    associatedtype State: Hashable & GeneratedModelFields
    associatedtype Action: Hashable & Sendable
    associatedtype Configuration: GeneratedModelConfiguration = EmptyModelConfiguration
    associatedtype Effects: Sendable = Never
}

/// A machine's `State` carries no conformance requirement here. An authored state gets its conformances from a
/// macro, and Swift does not always expand that macro when a machine's conformance is checked from inside a generic
/// call in another file. `ModelDefinition.State` keeps the requirement for generic code over a model.
public protocol GeneratedModelMachine: StateMachine {
    associatedtype State
    associatedtype Configuration: GeneratedModelConfiguration = EmptyModelConfiguration
    associatedtype Effects: Sendable = Never
    var state: State { get }
    /// The machines a check starts from: every legal start of `configuration`, or a random sample of them when
    /// `sampled` and the model draws its starts from random subsets.
    @_documentation(visibility: internal)
    static func _starts(configuration: Configuration, sampled: Bool) throws -> InitialEvaluationOutcomes<Self>
    /// Whether the model draws its starts from random subsets, so a simulation can sample them.
    @_documentation(visibility: internal)
    static var _samplesStarts: Bool { get }
}

extension GeneratedModelMachine {
    @_documentation(visibility: internal)
    public static func _starts(configuration: Configuration, sampled: Bool) throws -> InitialEvaluationOutcomes<Self> {
        throw ExplorationError.configurationMismatch
    }
    @_documentation(visibility: internal)
    public static var _samplesStarts: Bool { false }
}

/// A generated machine whose model declares public-action expectations (`Expect`).
@_documentation(visibility: internal)
public protocol _PublicActionChecking: PublicDispatchMachine where State: Sendable & Equatable {
    /// The model's public state as TLA+ values, for the expectation's formal contract.
    static func _interactionProjection(_ state: State) throws -> TLAStateProjection
    /// The action as a TLA+ call, for the expectation's formal contract.
    static func _interactionCall(for action: Action) throws -> FormalActionCall
    /// A machine that starts at `state`, which the checker sends the expected action to.
    static func _interactionMachine(_ state: State, configuration: Configuration) throws -> Self
}

/// A member needs only the legal starts for its configuration. Composed
/// machines have those starts without a flat generated state constructor.
@_documentation(visibility: internal)
public protocol _ConfiguredStarts: StateMachine {
    associatedtype Configuration: GeneratedModelConfiguration
    static func initialMachines(configuration: Configuration) throws -> [Self]
}

/// `State` carries no conformance requirement, for the reason given on `GeneratedModelMachine`.
public protocol ConfiguredGeneratedModel: _ConfiguredStarts {
    associatedtype State
    var state: State { get }
    static func makeMachine(_ initial: State, configuration: Configuration) throws -> Self
}

/// A generated machine that can be linked without binding any model parameters.
public protocol ParameterlessGeneratedModel: ConfiguredGeneratedModel where Configuration == EmptyModelConfiguration {
    static func initialMachines() throws -> [Self]
    static func makeMachine(_ initial: State) throws -> Self
}

// An unsupported machine cannot recover a root by running all its initializers.
extension StateMachine {
    @_documentation(visibility: internal)
    public static func _recordedInitial(_ projection: TLAStateProjection) throws -> Self? { nil }
}

extension _ConfiguredStarts {
    @_documentation(visibility: internal)
    public static func _recordedInitial(_ projection: TLAStateProjection, configuration: Configuration) throws -> Self? { nil }
}

extension ParameterlessGeneratedModel {
    public static func initialMachines(configuration: Configuration) throws -> [Self] { try initialMachines() }
    public static func makeMachine(_ initial: State, configuration: Configuration) throws -> Self { try makeMachine(initial) }
}

extension StateMachine {
    public func successor(for action: Action, matching target: Snapshot) throws -> Self? {
        try successors().first { $0.action == action && $0.machine.snapshot == target }?.machine
    }

    /// Checks the selected properties and optional deadlocks from this machine's current snapshot.
    /// Exceeding the state budget throws `ExplorationError.stateLimitExceeded`.
    public func check(properties: Set<Property>, checkDeadlock: Bool, maximumStates: Int) throws -> NativeCheckResult<Self> {
        try ReachabilityGraph.check(initialMachines: [self], maximumStates: maximumStates,
            checking: ModelChecks(properties: properties, checkDeadlock: checkDeadlock))
    }

    public func selectedInitialMachine(from formalJSON: TLAJSONStateProjection) throws -> Self? { nil }

    public static var hasActionConstraint: Bool { false }

    public func satisfiesActionConstraint(to successor: Self,
        checking context: inout CheckingContext<CheckingRegisters>) throws -> Bool { true }

    public func visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>,
                                _ visit: (Self) throws -> Bool) throws -> Bool {
        throw ExplorationError.unsupportedActionSampling
    }

    public func successors(checking context: inout CheckingContext<CheckingRegisters>) throws -> [(action: Action, machine: Self)] {
        var result: [(action: Action, machine: Self)] = []
        _ = try visitSuccessors(checking: &context) { action, machine in
            result.append((action, machine))
            return true
        }
        return result
    }

    public func successors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Self] {
        var result: [Self] = []
        _ = try visitSuccessors(for: action, checking: &context) { successor in
            result.append(successor)
            return true
        }
        return result
    }

    public func visitValidationOutcomes(
        checking context: inout CheckingContext<CheckingRegisters>,
        _ visit: (Action, Self) throws -> Bool,
        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool
    ) throws -> Bool {
        try visitValidationCandidates(actionCandidates(), visit, onEvaluationFailure: onEvaluationFailure) { action, yield in
            try visitSuccessors(for: action, checking: &context, yield)
        }
    }

    /// Keep action order and distinguish evaluation failures from throws in
    /// the consumer, whether the machine produces one action or a whole row.
    func visitValidationCandidates(
        _ candidates: [Action], _ visit: (Action, Self) throws -> Bool,
        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool,
        outcomes: (Action, (Self) throws -> Bool) throws -> Bool
    ) throws -> Bool {
        // Every candidate invokes its visitor synchronously before returning.
        try withoutActuallyEscaping(visit) { visit in
            var found = false
            for action in candidates {
                var keepGoing = true
                var callbackFailed = false
                do {
                    let actionFound = try outcomes(action) { successor in
                        found = true
                        do {
                            keepGoing = try visit(action, successor)
                            return keepGoing
                        } catch {
                            callbackFailed = true
                            throw error
                        }
                    }
                    found = found || actionFound
                    if !keepGoing { return found }
                } catch let failure as MachineActionEvaluationFailure<Action>
                    where !callbackFailed && failure.reason.isModelEvaluationFailure {
                    if try !onEvaluationFailure(failure.action, failure.reason) { return found }
                } catch let reason as NativeMachineEvaluationError where !callbackFailed && reason.isModelEvaluationFailure {
                    if try !onEvaluationFailure(action, reason) { return found }
                }
            }
            return found
        }
    }
}

/// The missing evidence that prevents a native refinement verdict.
public enum NativeRefinementUnavailableReason: String, Equatable, Sendable {
    case viewOmittedSnapshots = "view-omitted-snapshots"
    case fingerprintOmittedSnapshots = "fingerprint-omitted-snapshots"
    case traversalContext = "traversal-context"
    case fairnessUnavailable = "fairness-unavailable"
    case noFairBehavior = "no-fair-behavior"
}

public enum ExplorationError: Error, Equatable, Sendable {
    case invalidStateLimit(Int)
    case invalidSimulationDepth(Int)
    case invalidSimulationTraceCount(Int)
    case simulationNotConfigured
    case stateLimitExceeded(Int)
    case initialStateLimitExceeded(actualCount: Int, maximumCount: Int)
    case levelOverflow
    case noInitialStates
    case assumptionViolated
    case configurationMismatch
    case traceTargetNotReachable
    /// Zero identifies the starting snapshot. Subsequent indices identify action destinations.
    case replayMismatch(step: Int)
    case refinementUnavailable(NativeRefinementUnavailableReason)
    case undeclaredReachabilityProperty(String)
    case unsupportedValidationProperty(String)
    case viewRequiresStreamingValidation
    case unsupportedActionSampling
}

/// A concrete state or edge that does not satisfy its declared abstraction.
public enum RefinementFailure<State: Hashable & Sendable, Action: Hashable & Sendable>: Equatable, Sendable {
    case initialState(State)
    case fairness(scope: String, witness: FairLassoWitness<State, Action?>)
    case transition(source: State, action: Action, target: State)
}

public enum ReachabilityOutcome<Snapshot: Hashable & Sendable>: Equatable, Sendable {
    case reached(Snapshot)
    /// Exhaustion without a match within the selected constraints and with no known omissions.
    case unreachable
    /// The check found no match and VIEW omitted at least one complete snapshot.
    case notReachedWithinView
    /// The check found no match in a traversal scoped by fingerprint collisions or a shared checking context.
    case notReachedWithinTraversal
}

public enum SafetyViolation<Property: Hashable & Sendable>: Hashable, Sendable {
    case invariant(Property)
    case deadlock
}

/// What native traversal knew about admission of the decisive safety finding.
public enum NativeCounterexampleAdmission: Equatable, Sendable {
    /// The finding was at an already admitted state.
    case admitted
    case excludedByActionConstraint
    case excludedByStateConstraint
    /// Checking stopped without establishing admission or exclusion of the arrival.
    case unclassified
}

/// A decisive safety result. Other selected properties have no established verdict.
public struct SafetyCounterexample<Machine: StateMachine>: Sendable {
    public let violations: [SafetyViolation<Machine.Property>]
    public let trace: [(action: Machine.Action?, state: Machine.Snapshot)]
    public let checking: ModelChecks<Machine.Property>
    /// A check can probe a state that the traversal does not admit. This says nothing about public send.
    public internal(set) var admission: NativeCounterexampleAdmission = .unclassified
    package let configurationSource: Machine
    package var branchIDs: [Int: Int] = [:]
    package var locations: [Int: AuthoredBranchLocation] = [:]
    package var branchEvidence: [Int: ObservedBranchEvidence] = [:]
    package var slots: [Int: Int] = [:]
    package var reached: ReachabilityGraph<Machine>.ArrivalPaths = [:]

    package func reachabilityWitness(for property: Machine.Property)
        -> [(action: Machine.Action?, state: Machine.Snapshot)]? { reached[property] }

    /// Zero is the starting snapshot. A transition can lack an unambiguous authored arm.
    public func branch(at step: Int) -> AuthoredBranchLocation? {
        branchIDs[step].flatMap { locations[$0] }
    }

    /// The authored declaration of an invariant violated in this counterexample.
    public func invariantLocation(for property: Machine.Property) -> AuthoredBranchLocation? {
        guard violations.contains(.invariant(property)) else { return nil }
        return Machine.authoredInvariantLocations[property]
    }

    public var unevaluatedProperties: Set<Machine.Property> {
        checking.properties.subtracting(violations.compactMap {
            if case .invariant(let property) = $0 { return property }
            return nil
        })
    }
}

public enum NativeCheckResult<Machine: StateMachine>: Sendable {
    case counterexample(SafetyCounterexample<Machine>)
    case exhausted(ReachabilityGraph<Machine>)
}

/// A small, immutable publication. Only a borrow of the finished evidence crosses the
/// projection boundary. Two projections resume independent values of the same checker.
package final class CheckedGraph<Machine: StateMachine> {
    private let evidence: CheckedEvidence<Machine>

    fileprivate init(_ evidence: consuming CheckedEvidence<Machine>) {
        self.evidence = evidence
    }

    fileprivate var facts: CheckedEvidence<Machine> {
        _read { yield evidence }
    }

    package var topology: StateGraph { evidence.topology }
    package var confirmedStarts: Set<Machine.Property> { evidence.confirmedStarts }

    func partialFindings() throws -> ReachabilityGraph<Machine>.PartialFindings {
        try evidence.partialFindings()
    }

    package func project(
        machine: Machine, starts: [Machine], checking: ModelChecks<Machine.Property>, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        fairnessFailure: (any Error)? = nil, summary: MachineValidationSummary<Machine.Property>
    ) throws -> ReachabilityGraph<Machine> {
        guard summary.completion == .exhausted else { throw ExplorationError.configurationMismatch }
        return try .init(machine: machine, starts: starts, rows: self, checking: checking, behavior: behavior,
            fairness: fairness, enabledness: summary.fairnessEnabledness,
            fairnessFailure: fairnessFailure ?? summary.fairnessFailure, identityEvidence: summary.identityEvidence,
            checkingContextAccess: summary.checkingContextAccess, stateComparison: summary.stateComparison,
            searchIdentity: summary.searchIdentity)
    }

}

/// A retained search has one owner. Before publication the visitor can record concrete
/// arrivals, including an excluded candidate. After publication only value observations remain.
struct CheckedEvidence<Machine: StateMachine>: ~Copyable {
    private(set) var topology = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    private var columns = CheckedColumns<Machine.Snapshot, Machine.Action>()
    fileprivate private(set) var continuation: (checker: CheckerRun, claim: ClaimID)?

    init() {}

    func representative(_ id: Int) -> Machine.Snapshot { columns.states[id] }

    private var rows: PhysicalRows? = .init()
    private var choices: [Int: ChoiceReceipt] = [:]
    private var repeats: [Int: Int] = [:]

    mutating func close(_ source: Int) throws {
        guard rows != nil else { throw ExplorationError.configurationMismatch }
        try rows!.close(source)
    }

    private mutating func seal(complete: Bool) throws {
        guard let writer = rows.take() else { throw ExplorationError.configurationMismatch }
        topology = try writer.finish(count: columns.states.count, complete: complete)
        try columns.verify(topology)
    }

    mutating func publish(to engine: inout CheckerRun, starts: [Machine]) throws -> Checker.Output {
        try seal(complete: engine.closedAllRows)
        let slots = columns.redirects.keys.sorted().map { $0 + 1 }
        return try respond(.sealed(graph: topology, projected: slots), to: &engine, starts: starts)
    }

    /// The engine selects an occurrence. Independently execute its concrete
    /// operation before confirming it, even when both endpoints are roots.
    func respond(_ reply: Checker.StepInput, to engine: inout CheckerRun, starts: [Machine]) throws -> Checker.Output {
        var replay = ConcreteReplay<Machine>()
        return try engine.ask(reply) { source, target, slot, first in
            let row = try columns.receipt(slot, from: source, to: target, in: topology)
            guard !row.redirected else { return false }
            let before = columns.states[source - 1]
            if first {
                guard topology.initial.contains(source),
                      let root = starts.first(where: { $0.snapshot == before }) else { return false }
                replay = try ConcreteReplay(root)
            }
            return try replay.confirm(from: before, action: row.move, target: row.actual,
                                      ordinal: repeats[slot] ?? 1, choice: choices[slot], at: (slot, row.visit))
        }
    }

    consuming func finish(_ engine: borrowing CheckerRun, discovery: Discovery, redirects: Set<Int>, question: ClaimID?) throws -> CheckedGraph<Machine> {
        if rows != nil { try seal(complete: false) }
        let graph = topology
        guard columns.redirects.count == redirects.count, redirects.allSatisfy({ columns.redirects[$0] != nil }),
              discovery.count == graph.count, engine.waitingClaim == (question?.number ?? 0) else {
            throw ExplorationError.configurationMismatch
        }
        var roots = 0
        for target in 0..<discovery.count {
            let arrival = try discovery.predecessor(target)
            if let (source, slot) = arrival {
                guard source >= 0, source < target, !redirects.contains(slot - 1),
                      EngineGraphs.connects(slot, from: source + 1, to: target + 1, in: graph) else {
                    throw ExplorationError.configurationMismatch
                }
            } else {
                guard graph.initial.indices.contains(roots), graph.initial[roots] == target + 1 else {
                    throw ExplorationError.configurationMismatch
                }
                roots += 1
            }
        }
        guard roots == graph.initial.count else { throw ExplorationError.configurationMismatch }
        if let question {
            guard engine.searchedAll, roots > 0, question.number == 1, claims.count == conditions.count,
                  !claims.isEmpty else { throw ExplorationError.configurationMismatch }
            continuation = (copy engine, question)
        }
        self.discovery = discovery
        return CheckedGraph(self)
    }

    fileprivate var snapshots: [Machine.Snapshot] { columns.states }
    fileprivate var actions: [Machine.Action] { columns.moves }
    fileprivate var initialIDs: [Int] { topology.initial.map { $0 - 1 } }
    fileprivate private(set) var discovery = Discovery()
    // Admission binds an occurrence to its physical row only after the Checker answers.
    // Exclusions and redirections remain candidate evidence, never accepted moves.
    var finiteBindings: [Machine.Property: FiniteSafety<Machine.Snapshot>] = [:]
    fileprivate var finiteReceipts: [Machine.Property: FiniteSafetyReceipt] = [:]
    private var rejected: [(property: Machine.Property, leaf: Int, move: Bool)] = []

    mutating func reject(_ property: Machine.Property, leaf: Int, move: Bool) {
        rejected.append((property, leaf, move))
    }

    private mutating func bindFinite(state: Int, slot: Int?) {
        for failure in rejected {
            finiteReceipts[failure.property, default: .init()].record(
                leaf: failure.leaf, state: state, move: failure.move ? slot : nil)
        }
    }

    private var pendingMove = 0
    private var currentVisit = 0
    private var firstBoundary: [Machine.Property: Int] = [:]
    func boundaryVisit(for property: Machine.Property) -> Int? { firstBoundary[property] }
    var claims: [Machine.Property] = []
    var conditions: [Machine.Property: TemporalCondition<@Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool>] = [:]
    private(set) var confirmedStarts: Set<Machine.Property> = []

    func excludedStart(for property: Machine.Property) -> Machine.Snapshot? {
        guard let probe = temporalProbeWitnesses[property],
              probe.arrival.source == nil, probe.arrival.action == nil else { return nil }
        return probe.snapshot
    }

    mutating func confirmExcludedStart(_ property: Machine.Property) throws {
        guard let probe = temporalProbeWitnesses[property],
              confirmedStarts.insert(property).inserted else { throw ExplorationError.configurationMismatch }
        if lastViolation == nil {
            lastViolation = .arrival(probe.snapshot, probe.arrival, [.invariant(property)])
        }
    }

    /// How a checked state was first reached. Both fields are nil for an initial state.
    fileprivate struct Arrival: Sendable {
        let source: Int?
        let action: Machine.Action?
        let occurrence: Int
    }

    /// The successful callback's concrete ordinal counts even a constraint exclusion.
    mutating func beginArrival(_ ordinal: Int, host: Int) {
        rejected.removeAll(keepingCapacity: true)
        currentVisit = host
        pendingMove = ordinal
        currentArrival = nil
    }

    mutating func admit(_ snapshot: Machine.Snapshot, id: Int, predecessor: Int?) throws {
        try columns.admit(snapshot, as: .init(number: id + 1))
        if predecessor == nil {
            guard rows != nil else { throw ExplorationError.configurationMismatch }
            try rows!.root(id + 1)
            bindFinite(state: id + 1, slot: nil)
        }
    }

    func discovered(_ id: Int, recording index: inout Discovery.Writer?, from source: Int?,
                    on machine: Machine, action: Machine.Action?, choice: RecordedChoice? = nil) throws {
        try index?.append(id: id, source: source, slot: source == nil ? 0 : columns.moves.count,
                          occurrence: pendingMove, machine: machine, action: action, choice: choice)
    }

    mutating func retain(_ action: Machine.Action, snapshot: Machine.Snapshot, redirected: Bool, local: Int,
                         source: Int, target: Int, ordinal: Int, choice: RecordedChoice?) throws {
        guard rows != nil, columns.states.indices.contains(target), columns.states.indices.contains(source),
              redirected || columns.states[target] == snapshot else { throw ExplorationError.configurationMismatch }
        let slot = try columns.append(action, actual: snapshot, redirected: redirected, visit: pendingMove, keptInRow: local)
        try rows!.append(from: source + 1, to: target + 1, slot: slot)
        if let choice, !choice.taken.isEmpty {
            choices[slot] = ChoiceReceipt(slot: slot, visit: pendingMove, ordinal: ordinal, script: choice)
        }
        if ordinal > 1 { repeats[slot] = ordinal }
        if !redirected { bindFinite(state: target + 1, slot: columns.moves.count) }
    }

    /// A finding that can end a decisive run: a checked arrival, or a deadlocked state.
    fileprivate enum Finding {
        case arrival(Machine.Snapshot, Arrival, [SafetyViolation<Machine.Property>])
        case deadlock(state: Int)
    }

    /// Invariants violated at the first arrival at each state, in the order the machine reports them.
    fileprivate private(set) var violations: [Machine.Snapshot: [SafetyViolation<Machine.Property>]] = [:]
    fileprivate private(set) var deadlocked: [Int] = []
    fileprivate private(set) var temporalProbeWitnesses: [Machine.Property: (snapshot: Machine.Snapshot, arrival: Arrival)] = [:]
    fileprivate private(set) var goalWitnesses: [Machine.Property: (snapshot: Machine.Snapshot, arrival: Arrival)] = [:]
    fileprivate private(set) var goalStates: [Machine.Property: Set<Machine.Snapshot>] = [:]
    fileprivate private(set) var arrivals: [Machine.Snapshot: Arrival] = [:]
    fileprivate private(set) var firstEvaluationFailure: MachineActionEvaluationFailure<Machine.Action>?
    fileprivate private(set) var lastViolation: Finding?
    fileprivate private(set) var lastGoal: Finding?
    /// The arrival whose invariant failures arrive now, and whether it is the first at its state.
    private var currentArrival: (snapshot: Machine.Snapshot, arrival: Arrival, recorded: Bool)?
    /// Claims bind while the candidate is live, before admission or a decisive reply.
    mutating func record(_ event: MachineValidationEvent<Machine>, decisive: Bool = false) {
        switch event {
        case .state, .edge: break
        case .invariantFailure(let property, let snapshot, let predecessor, let action):
            let arrival = Arrival(source: predecessor, action: action, occurrence: pendingMove)
            // One check reports each failed invariant of one arrival in a row.
            if let current = currentArrival, current.snapshot == snapshot,
               current.arrival.source == predecessor, current.arrival.action == action,
               case .arrival(_, _, let failures)? = lastViolation {
                lastViolation = .arrival(snapshot, arrival, failures + [.invariant(property)])
            } else {
                currentArrival = (snapshot, arrival, violations[snapshot] == nil)
                lastViolation = .arrival(snapshot, arrival, [.invariant(property)])
            }
            if currentArrival?.recorded == true { violations[snapshot, default: []].append(.invariant(property)) }
            if arrivals.index(forKey: snapshot) == nil { arrivals[snapshot] = arrival }
        case .temporalSafetyProbeFailure(let property, let snapshot, let predecessor, let action):
            let arrival = Arrival(source: predecessor, action: action, occurrence: pendingMove)
            if temporalProbeWitnesses[property] == nil {
                firstBoundary[property] = currentVisit
                temporalProbeWitnesses[property] = (snapshot, arrival)
            }
            if decisive { lastViolation = .arrival(snapshot, arrival, [.invariant(property)]) }
        case .deadlock(let state):
            deadlocked.append(state)
            currentArrival = nil
            lastViolation = .deadlock(state: state)
        case .reachability(let property, let snapshot, let predecessor, let action):
            let arrival = Arrival(source: predecessor, action: action, occurrence: pendingMove)
            goalStates[property, default: []].insert(snapshot)
            if goalWitnesses[property] == nil { goalWitnesses[property] = (snapshot, arrival) }
            if arrivals.index(forKey: snapshot) == nil { arrivals[snapshot] = arrival }
            lastGoal = .arrival(snapshot, arrival, [])
        case .evaluationFailure(_, let action, let reason):
            if firstEvaluationFailure == nil { firstEvaluationFailure = .init(action: action, reason: reason) }
        }
    }

    /// Discovery follows concrete admissions only. Never resolve a prefix by looking for another
    /// action with the same label and target. The parent slot is fixed at admission.
    fileprivate func prefix(endingAt id: Int) throws -> Trace {
        try Self.prefix(endingAt: id, discovery: discovery, topology: topology, redirects: Set(columns.redirects.keys))
    }

    fileprivate static func prefix(endingAt id: Int, discovery: Discovery,
                                   topology: StateGraph, redirects: Set<Int>) throws -> Trace {
        try discovery.prefix(endingAt: id, root: { topology.initial.contains($0 + 1) },
            edge: { source, slot, target in
                !redirects.contains(slot - 1) && EngineGraphs.connects(slot, from: source + 1, to: target + 1, in: topology)
            })
    }

    fileprivate func trace(to finding: Finding, observing evidence: ValidationBranchEvidence? = nil) throws
        -> (steps: [(action: Machine.Action?, state: Machine.Snapshot)], branches: [Int: ObservedBranchEvidence], slots: [Int: Int]) {
        let goal: Int
        let final: (action: Machine.Action, state: Machine.Snapshot)?
        switch finding {
        case .deadlock(let state):
            goal = state
            final = nil
        case .arrival(let snapshot, let arrival, _):
            guard let source = arrival.source, let action = arrival.action else { return ([(nil, snapshot)], [:], [:]) }
            goal = source
            final = (action, snapshot)
        }
        let prefix = try prefix(endingAt: goal)
        var steps: [(action: Machine.Action?, state: Machine.Snapshot)] = [(nil, snapshots[prefix.path[0] - 1])]
        var branches: [Int: ObservedBranchEvidence] = [:]
        var slots: [Int: Int] = [:]
        for edge in prefix.edges {
            if let branch = evidence?.edges[edge - 1] { branches[steps.count] = branch }
            slots[steps.count] = edge
            steps.append((actions[edge - 1], snapshots[topology.targets[edge - 1] - 1]))
        }
        if let final {
            if let evidence = evidence?.decisiveArrival { branches[steps.count] = evidence }
            steps.append((final.action, final.state))
        }
        return (steps, branches, slots)
    }

    func partialFindings() throws -> ReachabilityGraph<Machine>.PartialFindings {
        func paths(_ findings: [Machine.Property: (snapshot: Machine.Snapshot, arrival: Arrival)]) throws
            -> ReachabilityGraph<Machine>.ArrivalPaths {
            try findings.mapValues { try trace(to: .arrival($0.snapshot, $0.arrival, [])).steps }
        }
        return try (goals: paths(goalWitnesses), temporalSafety: paths(temporalProbeWitnesses))
    }
}

/// A reachable graph with native safety and temporal results for one finite configuration.
/// A VIEW limits the graph to the search's representatives. Witnesses use observed concrete edges.
public struct ReachabilityGraph<Machine: StateMachine>: Sendable {
    /// One run of the search: the checks, whether a violation or a goal ends it, the fairness whose
    /// enabledness it records, and the receiver of its events.
    package typealias Search = (
        _ checking: ModelChecks<Machine.Property>, _ stopOnViolation: Bool, _ stopOnReachability: Bool,
        _ fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        _ retaining: Bool, _ observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> (summary: MachineValidationSummary<Machine.Property>, graph: CheckedGraph<Machine>?)

    package typealias ArrivalPaths = [Machine.Property: [(action: Machine.Action?, state: Machine.Snapshot)]]
    package typealias PartialFindings = (goals: ArrivalPaths, temporalSafety: ArrivalPaths)

    package struct CheckObservation {
        package let resolveFairness: ((Machine) throws -> [MachineFairnessCondition<Machine.Snapshot, Machine.Action>])?
        package let fairnessResolved: (Bool) -> Void
        package let partialFindings: (PartialFindings) -> Void
    }

    private let machine: Machine
    /// Numbered topology: states in discovery order, and the edges of state `s` at
    /// positions `offsets[s]..<offsets[s + 1]` of `targets` and `actions`.
    private let snapshots: [Machine.Snapshot]
    private let ids: [Machine.Snapshot: Int]
    private let topology: StateGraph
    private var initialIDs: [Int] { topology.initial.map { $0 - 1 } }
    private var offsets: [Int] { topology.offsets }
    private let actions: [Machine.Action]
    private let redirects: Set<Int>
    private var failedRefinementSlot: [Machine.Property: Int] = [:]
    private let arrivals: [Machine.Snapshot: CheckedEvidence<Machine>.Arrival]
    private let discovery: Discovery
    public let safetyViolations: [Machine.Snapshot: [SafetyViolation<Machine.Property>]]
    /// States with no executable successor, before constraint filtering or check selection.
    public let deadlockedStates: Set<Machine.Snapshot>
    public let reachabilityResults: [Machine.Property: ReachabilityOutcome<Machine.Snapshot>]
    package let reachabilityTargets: [Machine.Property: Set<Machine.Snapshot>]
    public private(set) var refinementFailures: [Machine.Property: RefinementFailure<Machine.Snapshot, Machine.Action>] = [:]
    private var refinementUnavailableReasons: [Machine.Property: NativeRefinementUnavailableReason] = [:]
    public private(set) var temporalResults: [Machine.Property: TemporalAnalysis<Machine.Snapshot, Machine.Action?>] = [:]
    private var checker: TemporalGraphAdapter<Int, Machine.Action, Int>?
    package let selectedFairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]
    /// Selected fairness scope, then state number.
    private let fairnessEnabledness: [[Bool]]?
    package let fairnessFailure: (any Error)?
    public let checking: ModelChecks<Machine.Property>
    public let behavior: ModelBehavior
    /// State identity used by the search that produced this graph.
    public let searchIdentity: NativeSearchIdentity
    public let stateComparison: NativeStateComparison
    /// Observed successor and action-constraint context access, when captured by this traversal.
    public let checkingContextAccess: NativeCheckingContextAccess?
    private let viewOmittedSnapshots: Bool
    /// The compiler certifies the claims selected for symmetry reduction. A later
    /// arbitrary mapping of these representatives has no such certificate.
    private let symmetryOmittedSnapshots: Bool
    /// The fingerprint table merged at least two unequal complete snapshots during this search.
    public let fingerprintOmittedSnapshots: Bool

    package enum RefinementVerdict: Sendable {
        case satisfied
        case violated(RefinementFailure<Machine.Snapshot, Machine.Action>)
        case unavailable(NativeRefinementUnavailableReason)
    }

    /// The verdict for a selected refinement. A concrete failure is decisive even if VIEW omitted other behavior.
    package func refinementVerdict(for property: Machine.Property) -> RefinementVerdict {
        let failure = refinementFailures[property]
        let reason = refinementUnavailableReasons[property]
        let scope = refinementScopeLimit
        switch ProjectionReview.evidenceSelection(hasFailure: failure != nil, hasSpecificReason: reason != nil, scopeLimited: scope != nil) {
        case .concreteFailure:
            guard let failure else { preconditionFailure("Refinement evidence lacks its failure") }
            return .violated(failure)
        case .specificUnavailable:
            guard let reason else { preconditionFailure("Refinement evidence lacks its reason") }
            return .unavailable(reason)
        case .scopeUnavailable:
            guard let scope else { preconditionFailure("Refinement evidence lacks its scope") }
            return .unavailable(scope)
        case .satisfied: return .satisfied
        }
    }

    private var refinementScope: ProjectionScope {
        ProjectionReview.scopeLimit(traversal: checkingContextAccess?.mayDependOnTraversal == true,
            view: viewOmittedSnapshots || symmetryOmittedSnapshots, fingerprint: fingerprintOmittedSnapshots)
    }

    private var refinementScopeLimit: NativeRefinementUnavailableReason? {
        switch refinementScope {
        case .traversal: .traversalContext
        case .view: .viewOmittedSnapshots
        case .fingerprint: .fingerprintOmittedSnapshots
        case .full: nil
        }
    }

    public var initialStates: Set<Machine.Snapshot> { Set(initialIDs.map { snapshots[$0] }) }

    /// Snapshot-labeled graph edges. VIEW or a fingerprint collision can redirect an edge to a retained representative.
    public var transitions: [Machine.Snapshot: [(action: Machine.Action, target: Machine.Snapshot)]] {
        Dictionary(uniqueKeysWithValues: snapshots.indices.map { source in
            (snapshots[source], (offsets[source]..<offsets[source + 1]).map { (actions[$0], snapshots[topology.targets[$0] - 1]) })
        })
    }

    package var stateCount: Int { snapshots.count }
    package var edgeCount: Int { topology.targets.count }
    /// States in discovery order.
    package var states: [Machine.Snapshot] { snapshots }

    package func contains(_ snapshot: Machine.Snapshot) -> Bool { ids.index(forKey: snapshot) != nil }

    /// The actions of the edges that leave `snapshot`: the actions possible there. None for a state outside the graph.
    package func actions(leaving snapshot: Machine.Snapshot) -> ArraySlice<Machine.Action> {
        guard let source = ids[snapshot] else { return [] }
        return actions[offsets[source]..<offsets[source + 1]]
    }

    package func forEachEdge(_ body: (Machine.Snapshot, Machine.Action, Machine.Snapshot) throws -> Void) rethrows {
        for source in snapshots.indices {
            for position in offsets[source]..<offsets[source + 1] {
                try body(snapshots[source], actions[position], snapshots[topology.targets[position] - 1])
            }
        }
    }

    public init(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>? = nil,
        behavior: ModelBehavior = .specification) throws {
        try self.init(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, behavior: behavior, fairness: nil)
    }

    package init(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>?,
        behavior: ModelBehavior, fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?) throws {
        try self.init(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
            behavior: behavior, fairness: fairness, search: Self.search(initialMachines, maximumStates: maximumStates))
    }

    package init(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>?,
        behavior: ModelBehavior, fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?,
        search: Search) throws {
        guard case .exhausted(let graph) = try Self.run(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, behavior: behavior, fairness: fairness, stopOnViolation: false,
            stopOnReachability: nil, search: search) else {
            throw ExplorationError.configurationMismatch
        }
        self = graph
    }

    /// Checks generated transitions in breadth-first order and stops at a safety violation.
    public static func check(initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Machine.Property>? = nil, behavior: ModelBehavior = .specification) throws -> NativeCheckResult<Machine> {
        try check(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, behavior: behavior, fairness: nil)
    }

    package static func check(
        initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Machine.Property>?, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?) throws -> NativeCheckResult<Machine> {
        try check(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
            behavior: behavior, fairness: fairness, search: Self.search(initialMachines, maximumStates: maximumStates))
    }

    package static func check(
        initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Machine.Property>?, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?,
        search: Search, observation: CheckObservation? = nil) throws -> NativeCheckResult<Machine> {
        switch try run(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
            behavior: behavior, fairness: fairness, stopOnViolation: true, stopOnReachability: nil,
            search: search, observation: observation) {
        case .exhausted(let graph): return .exhausted(graph)
        case .counterexample(let counterexample): return .counterexample(counterexample)
        case .goal: throw ExplorationError.configurationMismatch
        }
    }

    package static func reachabilityWitness(initialMachines: [Machine], property: Machine.Property,
        maximumStates: Int) throws -> [(action: Machine.Action?, state: Machine.Snapshot)]? {
        guard Machine.reachabilityProperties.contains(property) else {
            throw ExplorationError.undeclaredReachabilityProperty(String(reflecting: property))
        }
        switch try run(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: .init(properties: [property], checkDeadlock: false), behavior: .initialAndNext,
            fairness: nil, stopOnViolation: false, stopOnReachability: property,
            search: search(initialMachines, maximumStates: maximumStates)) {
        case .exhausted: return nil
        case .goal(let trace): return trace
        case .counterexample: throw ExplorationError.configurationMismatch
        }
    }

    /// The search over plain initial machines, without a VIEW.
    package static func search(_ initialMachines: [Machine], maximumStates: Int) -> Search {
        { checking, stopOnViolation, stopOnReachability, fairness, retaining, observe in
            try CheckerRun.validate(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness,
                retaining: retaining, observe: observe)
        }
    }

    private enum Ending {
        case exhausted(ReachabilityGraph<Machine>)
        case counterexample(SafetyCounterexample<Machine>)
        case goal([(action: Machine.Action?, state: Machine.Snapshot)])
    }

    private static func run(
        initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Machine.Property>?, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?,
        stopOnViolation: Bool, stopOnReachability: Machine.Property?, search: Search,
        observation: CheckObservation? = nil) throws -> Ending {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        guard let initialMachine = initialMachines.first else { throw ExplorationError.noInitialStates }
        let checking = checking ?? ModelChecks(properties: Set(Machine.Property.allCases), checkDeadlock: Machine.checksDeadlock)
        var scopes: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = []
        var fairnessFailure: (any Error)?
        // Later refinement queries still need the original raw enabledness.
        if behavior == .specification {
            do {
                scopes = try fairness ?? observation?.resolveFairness?(initialMachine) ?? initialMachine.fairnessConditions()
            } catch {
                fairnessFailure = error
            }
            observation?.fairnessResolved(fairnessFailure == nil)
        }
        let onPartialFindings = observation?.partialFindings
        let result: (summary: MachineValidationSummary<Machine.Property>, graph: CheckedGraph<Machine>?)
        do {
            result = try search(checking.retainingGraph, stopOnViolation, stopOnReachability != nil, scopes, true) { _ in }
        } catch let limit as ObservedNativeStateLimit {
            if let partial = limit.partialFindings as? PartialFindings { onPartialFindings?(partial) }
            throw limit
        }
        let summary = result.summary
        guard let capture = result.graph else {
            if case .evaluationFailure(let failure) = summary.completion { throw failure }
            throw ExplorationError.configurationMismatch
        }
        let decisiveFingerprint = summary.stateComparison == .fingerprint64
            && (summary.completion == .decisiveViolation || summary.completion == .decisiveReachability)
        guard TemporalObservations.identityIsValid(required: decisiveFingerprint, available: summary.identityEvidence != nil) else {
            throw ExplorationError.configurationMismatch
        }
        switch summary.completion {
        case .exhausted:
            return .exhausted(try capture.project(machine: initialMachine, starts: initialMachines, checking: checking, behavior: behavior,
                fairness: scopes, fairnessFailure: fairnessFailure, summary: summary))
        case .evaluationFailure(let reason):
            // A failing step ends the run; the error names the action, as the step itself throws it.
            if let failure = capture.facts.firstEvaluationFailure { throw failure }
            throw reason
        case .decisiveViolation:
            if !stopOnViolation && summary.initialStates == 0 { throw ExplorationError.noInitialStates }
            guard let finding = capture.facts.lastViolation else { throw ExplorationError.configurationMismatch }
            let violations: [SafetyViolation<Machine.Property>]
            switch finding {
            case .arrival(_, _, let failures): violations = failures
            case .deadlock: violations = [.deadlock]
            }
            let path = try capture.facts.trace(to: finding, observing: summary.branchEvidence)
            var witness = SafetyCounterexample<Machine>(violations: violations, trace: path.steps, checking: checking,
                                                        configurationSource: initialMachine)
            if case .deadlock = finding {
                witness.admission = .admitted
            } else if let admission = summary.decisiveArrivalExclusion {
                witness.admission = admission
            }
            witness.locations = Machine.authoredBranchLocations
            witness.slots = path.slots
            let partial = try capture.partialFindings()
            witness.reached = partial.goals
            witness.branchEvidence = path.branches
            witness.branchIDs = path.branches.compactMapValues { $0.yields.first(where: \.retained)?.arm }
            onPartialFindings?(partial)
            return .counterexample(witness)
        case .decisiveReachability:
            guard let finding = capture.facts.lastGoal else { throw ExplorationError.configurationMismatch }
            return .goal(try capture.facts.trace(to: finding).steps)
        }
    }

    package init(
        machine: Machine, starts: [Machine], rows capture: CheckedGraph<Machine>,
        checking: ModelChecks<Machine.Property>, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        enabledness: [[Bool]]?, fairnessFailure: (any Error)? = nil,
        identityEvidence: ValidationIdentityEvidence? = nil, checkingContextAccess: NativeCheckingContextAccess? = nil,
        stateComparison: NativeStateComparison, searchIdentity: NativeSearchIdentity) throws {
        guard !capture.facts.initialIDs.isEmpty else { throw ExplorationError.noInitialStates }
        guard TemporalObservations.identityIsValid(required: stateComparison == .fingerprint64 || searchIdentity != .fullSnapshot,
            available: identityEvidence != nil) else { throw ExplorationError.configurationMismatch }
        if let enabledness {
            guard enabledness.count == fairness.count,
                  enabledness.allSatisfy({ $0.count == capture.facts.snapshots.count }) else {
                throw ExplorationError.configurationMismatch
            }
        }
        self.machine = machine
        let snapshots = capture.facts.snapshots
        self.snapshots = snapshots
        var index: [Machine.Snapshot: Int] = [:]
        index.reserveCapacity(snapshots.count)
        for (number, state) in snapshots.enumerated() {
            guard index.updateValue(number, forKey: state) == nil else { throw ExplorationError.configurationMismatch }
        }
        ids = index
        topology = capture.facts.topology
        actions = capture.facts.actions
        redirects = identityEvidence?.redirectedEdges ?? []
        self.searchIdentity = searchIdentity
        self.stateComparison = stateComparison
        viewOmittedSnapshots = searchIdentity == .view && identityEvidence?.omittedSnapshots == true
        symmetryOmittedSnapshots = searchIdentity == .symmetry && identityEvidence?.omittedSnapshots == true
        fingerprintOmittedSnapshots = stateComparison == .fingerprint64 && identityEvidence?.fingerprintCollided == true
        self.checkingContextAccess = checkingContextAccess
        arrivals = capture.facts.arrivals
        discovery = capture.facts.discovery
        var violations = capture.facts.violations
        if checking.checkDeadlock {
            for state in capture.facts.deadlocked { violations[snapshots[state], default: []].append(.deadlock) }
        }
        safetyViolations = violations
        deadlockedStates = Set(capture.facts.deadlocked.map { snapshots[$0] })
        let goals = Set(Machine.reachabilityProperties).intersection(checking.properties)
        reachabilityTargets = Dictionary(uniqueKeysWithValues: goals.map { ($0, capture.facts.goalStates[$0] ?? []) })
        let missing: ReachabilityOutcome<Machine.Snapshot> = switch TemporalObservations.missingGoal(
            traversal: checkingContextAccess?.mayDependOnTraversal == true, view: viewOmittedSnapshots, fingerprint: fingerprintOmittedSnapshots) {
        case .unreachable: .unreachable
        case .view: .notReachedWithinView
        case .traversal: .notReachedWithinTraversal
        }
        reachabilityResults = Dictionary(uniqueKeysWithValues: goals.map { property in
            (property, capture.facts.goalWitnesses[property].map { .reached($0.snapshot) } ?? missing)
        })
        self.checking = checking
        self.behavior = behavior
        selectedFairness = fairness
        fairnessEnabledness = enabledness
        self.fairnessFailure = fairnessFailure
        let properties = capture.facts.conditions
        for (property, recorded) in capture.facts.temporalProbeWitnesses where properties[property] != nil {
            let trace = try capture.facts.trace(to: .arrival(recorded.snapshot, recorded.arrival, []))
            temporalResults[property] = .init(status: .violated, reason: .violatingSafetyPrefix,
                safetyPrefix: .init(states: trace.steps.map(\.state), actions: trace.steps.dropFirst().map(\.action),
                    isOutsideRetainedGraph: true))
        }
        var rows = ClaimRows<Machine>(topology: topology, snapshots: snapshots, actions: actions,
            redirects: redirects, fairness: fairnessFailure == nil ? fairness : [],
            enabledness: fairnessFailure == nil ? enabledness : nil)
        let traversalDependent = checkingContextAccess?.mayDependOnTraversal == true
        var pending = capture.facts.continuation?.checker
        var question = capture.facts.continuation.map { Checker.Output.temporalClaim(number: $0.claim) }
        for property in capture.facts.claims {
            guard let condition = properties[property] else { throw ExplorationError.configurationMismatch }
            CheckBreadcrumbs.current?.temporal(property, at: nil)
            let answer = try rows.evaluateClaim(condition, prior: temporalResults[property],
                safety: capture.facts.finiteBindings[property], receipt: capture.facts.finiteReceipts[property] ?? .init(),
                traversalDependent: traversalDependent, viewOmittedSnapshots: viewOmittedSnapshots,
                fingerprintOmittedSnapshots: fingerprintOmittedSnapshots, fairnessAvailable: fairnessFailure == nil)
            var trace = answer.trace
            guard let analysis = answer.analysis,
                  case .temporalClaim(let number)? = question,
                  capture.facts.claims.indices.contains(number.number - 1), capture.facts.claims[number.number - 1] == property else {
                throw ExplorationError.configurationMismatch
            }
            temporalResults[property] = analysis
            let status = analysis.status.authored
            if status != .violated { trace = .init(path: [], loop: [], edges: []) }
            let reply: Checker.StepInput
            if let boundary = analysis.safetyPrefix, boundary.isOutsideRetainedGraph {
                guard let witness = capture.facts.temporalProbeWitnesses[property],
                      witness.snapshot == boundary.states.last,
                      witness.arrival.action == boundary.actions.last.flatMap({ $0 }) else {
                    throw ExplorationError.configurationMismatch
                }
                trace = try witness.arrival.source.map { try capture.facts.prefix(endingAt: $0) }
                    ?? Trace(path: [], loop: [], edges: [])
                guard let receipt = capture.facts.boundaryVisit(for: property) else {
                    throw ExplorationError.configurationMismatch
                }
                reply = .checkedPrefix(trace: trace, boundary: receipt)
            } else if status == .violated && trace.loop.isEmpty {
                reply = .checkedPrefix(trace: trace, boundary: 0)
            } else {
                reply = .judged(status: status, trace: trace)
            }
            guard pending != nil else { throw ExplorationError.configurationMismatch }
            question = try capture.facts.respond(reply, to: &pending!, starts: starts)
            guard let response = try pending?.takeAnswer(), response.0 == number, response.1 == status, response.2 == trace else {
                throw ExplorationError.configurationMismatch
            }
        }
        if pending != nil {
            guard case .verdict? = question else { throw ExplorationError.configurationMismatch }
        }
        if fairnessFailure == nil { checker = rows.checker }
        refinementFailures = try machine.refinementFailures(in: &self, checking: checking.properties)
        checker = nil
    }

    /// A shortest path observed by this traversal, including its initial state.
    /// A checked step can require run-owned context that an application call does not receive.
    public func trace(to target: Machine.Snapshot) throws -> [(action: Machine.Action?, state: Machine.Snapshot)] {
        guard isReported(target) else { throw ExplorationError.traceTargetNotReachable }
        let goal: Int
        var boundary: (action: Machine.Action?, state: Machine.Snapshot)?
        if let id = ids[target] {
            goal = id
        } else {
            guard let arrival = arrivals[target], let source = arrival.source, let action = arrival.action else {
                return [(nil, target)]
            }
            goal = source
            boundary = (action, target)
        }
        let route = try CheckedEvidence<Machine>.prefix(endingAt: goal, discovery: discovery, topology: topology, redirects: redirects)
        var path: [(action: Machine.Action?, state: Machine.Snapshot)] = [(nil, snapshots[route.path[0] - 1])]
        path += route.edges.map { (actions[$0 - 1], snapshots[topology.targets[$0 - 1] - 1]) }
        if let boundary { path.append(boundary) }
        return path
    }

    /// Select among the concrete shortest discovery prefixes. Reports supply their own
    /// presentation order for ties. No claim evaluator or model expansion runs here.
    package func reportedViolation<Rendered>(
        of violation: SafetyViolation<Machine.Property>,
        render: ([(action: Machine.Action?, state: Machine.Snapshot)]) throws -> Rendered,
        precedes: (Rendered, Rendered) throws -> Bool) throws -> Rendered? {
        var selected: (length: Int, value: Rendered)?
        let targets = violation == .deadlock ? deadlockedStates :
            Set(safetyViolations.compactMap { $0.value.contains(violation) ? $0.key : nil })
        for target in targets {
            let path = try trace(to: target)
            if let selected, path.count > selected.length { continue }
            let candidate = try render(path)
            if let best = selected {
                let earlier = try path.count == best.length && precedes(candidate, best.value)
                guard TemporalOrder.prefersReport(length: path.count, over: best.length, earlier: earlier) else { continue }
            }
            selected = (path.count, candidate)
        }
        return selected?.value
    }

    package func refinementTrace(for property: Machine.Property) throws -> [(action: Machine.Action?, state: Machine.Snapshot)]? {
        switch refinementFailures[property] {
        case .initialState(let snapshot): return [(nil, snapshot)]
        case .transition(let source, _, _):
            guard let slot = failedRefinementSlot[property], let id = ids[source],
                  actions.indices.contains(slot - 1), !redirects.contains(slot - 1),
                  EngineGraphs.connects(slot, from: id + 1, to: topology.targets[slot - 1], in: topology) else {
                throw ExplorationError.configurationMismatch
            }
            return try trace(to: source) + [(actions[slot - 1], snapshots[topology.targets[slot - 1] - 1])]
        case .fairness, nil: return nil
        }
    }

    /// A graph state, a violating state, or a goal witness.
    private func isReported(_ snapshot: Machine.Snapshot) -> Bool {
        ids.index(forKey: snapshot) != nil || safetyViolations.index(forKey: snapshot) != nil
            || reachabilityResults.values.contains(.reached(snapshot))
    }
}

extension ReachabilityGraph {
    package func formalProjection(of snapshot: Machine.Snapshot) throws -> TLAStateProjection {
        guard isReported(snapshot) else { throw ExplorationError.traceTargetNotReachable }
        return try machine.formalProjection(of: snapshot)
    }

    package func formalCall(for action: Machine.Action) throws -> FormalActionCall {
        try machine.formalCall(for: action)
    }

    package mutating func temporalChecker() throws -> TemporalGraphAdapter<Int, Machine.Action, Int> {
        if let fairnessFailure { throw fairnessFailure }
        if let checker { return checker }
        let checker = try ClaimRows<Machine>(topology: topology, snapshots: snapshots, actions: actions,
            redirects: redirects, fairness: selectedFairness, enabledness: fairnessEnabledness).makeChecker()
        self.checker = checker
        return checker
    }

    @_documentation(visibility: internal)
    public mutating func _checkRefinement<Abstract: StateMachine>(
        _ property: Machine.Property, initialMachines: [Abstract], abstractBehavior: ModelBehavior = .specification,
        mapping: (Machine.Snapshot) throws -> Abstract
    ) throws -> RefinementFailure<Machine.Snapshot, Machine.Action>? {
        do {
            var slot: Int?
            let failure = try reviewProjection(initialMachines: initialMachines, abstractBehavior: abstractBehavior,
                                               mapping: mapping, rejectedSlot: &slot)
            failedRefinementSlot[property] = slot
            return failure
        } catch ExplorationError.refinementUnavailable(let reason) {
            refinementUnavailableReasons[property] = reason
            return nil
        }
    }

    /// Checks a native abstraction with stuttering, including its fairness.
    /// A nil result establishes refinement within the checked behavior. Insufficient
    /// evidence throws `ExplorationError.refinementUnavailable` with the reason.
    public mutating func refinementFailure<Abstract: StateMachine>(
        initialMachines: [Abstract], abstractBehavior: ModelBehavior = .specification,
        mapping: (Machine.Snapshot) throws -> Abstract
    ) throws -> RefinementFailure<Machine.Snapshot, Machine.Action>? {
        var slot: Int?
        return try reviewProjection(initialMachines: initialMachines, abstractBehavior: abstractBehavior,
                                    mapping: mapping, rejectedSlot: &slot)
    }

    private mutating func reviewProjection<Abstract: StateMachine>(
        initialMachines: [Abstract], abstractBehavior: ModelBehavior,
        mapping: (Machine.Snapshot) throws -> Abstract, rejectedSlot: inout Int?
    ) throws -> RefinementFailure<Machine.Snapshot, Machine.Action>? {
        guard let initial = initialMachines.first else { throw ExplorationError.noInitialStates }
        let fairness = abstractBehavior == .specification ? try initial.fairnessConditions() : []
        for machine in initialMachines {
            guard machine.hasSameConfiguration(as: initial) else { throw ExplorationError.configurationMismatch }
            guard try machine.assumptionsHold() else { throw ExplorationError.assumptionViolated }
        }
        let abstractInitial = Set(initialMachines.map(\.snapshot))
        let mapped = try snapshots.map { state in
            let value = try mapping(state)
            guard value.hasSameConfiguration(as: initial) else { throw ExplorationError.configurationMismatch }
            return value
        }
        var successors: [Abstract.Snapshot: [Abstract.Snapshot: Set<Abstract.Action>]] = [:]
        func abstractSuccessors(_ machine: Abstract) throws -> [Abstract.Snapshot: Set<Abstract.Action>] {
            if let known = successors[machine.snapshot] { return known }
            let result = try machine.successors().reduce(into: [Abstract.Snapshot: Set<Abstract.Action>]()) {
                $0[$1.machine.snapshot, default: []].insert($1.action)
            }
            successors[machine.snapshot] = result
            return result
        }
        let projections = mapped.map(\.snapshot)
        var projectionIDs: [Abstract.Snapshot: Int] = [:]
        let numbers = projections.map { snapshot in
            if let id = projectionIDs[snapshot] { return id }
            let id = projectionIDs.count
            projectionIDs[snapshot] = id
            return id
        }
        // A late query borrows Explore's physical rows. Abstract successors are lazy
        // and include enabled moves whose targets have no concrete representative.
        var run = _ModelRun(model: RetainedClaims(
            initialAllowed: initialIDs.map { abstractInitial.contains(projections[$0]) },
            offsets: topology.offsets, targets: topology.targets, redirects: redirects, projections: numbers,
            fairnessCount: fairness.count, scope: refinementScope, fairnessUnavailable: fairnessFailure != nil))
        guard run.model.review.validGraph else { throw ExplorationError.configurationMismatch }
        var committed = 0
        var checker: TemporalGraphAdapter<Int, Machine.Action, Int>?
        var fairnessWitness: FairLassoWitness<Int, Machine.Action?>?
        questions: while true {
            try Task.checkCancellation()
            var output: RetainedClaims.Output?
            let accepted = try ChoicePicker.$current.withValue(nil) {
                try run.drive(input: nil, guarded: false, committed: &committed, take: _checkingMove,
                              publish: { model in
                    guard !model._said.isEmpty else { return }
                    guard output == nil, model._said.count == 1 else {
                        throw ComposedRefusal(action: "overlapping refinement questions")
                    }
                    output = model._said.first
                    model._said.removeAll(keepingCapacity: true)
                }, settle: { _, _ in })
            }
            guard accepted, let output else { throw ComposedRefusal(action: "missing refinement answer") }
            switch output {
            case .transition(let source, let slot):
                let target = topology.targets[slot - 1] - 1
                let allowed = try abstractSuccessors(mapped[source])[projections[target]] != nil
                try _checkingAssertions(_AuthoredAssertions(sites: [])) { try run.model.answerTransition(allowed: allowed) }
            case .condition(let number):
                if checker == nil {
                    // Enabledness includes all abstract successors, even targets absent from the concrete graph.
                    for abstract in mapped { _ = try abstractSuccessors(abstract) }
                    checker = try temporalChecker()
                }
                guard let checker else { throw ExplorationError.configurationMismatch }
                let condition = fairness[number]
                let taken = try Dictionary(uniqueKeysWithValues: successors.map { source, edges in
                    (source, Set(try edges.compactMap { target, actions in
                        try actions.contains(where: condition.matches)
                            && (condition.changes?(source, target) ?? (source != target)) ? target : nil
                    }))
                })
                let enabled = Set(projections.indices.compactMap { id in
                    taken[projections[id]]?.isEmpty == false ? id : nil
                })
                fairnessWitness = try checker.fairnessViolation(initialStates: initialIDs,
                    isStrong: condition.isStrong, enabledStates: enabled,
                    takesAction: { source, target in
                        taken[projections[source]]?.contains(projections[target]) == true
                    })
                try _checkingAssertions(_AuthoredAssertions(sites: [])) {
                    try run.model.answerCondition(holds: fairnessWitness == nil)
                }
            case .behavior:
                guard let checker else { throw ExplorationError.configurationMismatch }
                let exists = try checker.hasFairBehavior(initialStates: initialIDs)
                try _checkingAssertions(_AuthoredAssertions(sites: [])) { try run.model.answerBehavior(exists: exists) }
            case .finished:
                break questions
            }
        }
        let result = run.model.review
        switch result.verdict {
        case .initialFailure:
            return .initialState(snapshots[initialIDs[result.initial]])
        case .transitionFailure:
            rejectedSlot = result.edge + 1
            return .transition(source: snapshots[result.source], action: actions[result.edge],
                target: snapshots[topology.targets[result.edge] - 1])
        case .fairnessFailure:
            guard let witness = fairnessWitness else { throw ExplorationError.configurationMismatch }
            return .fairness(scope: fairness[result.condition].name, witness: .init(
                prefix: witness.prefix.map { snapshots[$0] }, cycle: witness.cycle.map { snapshots[$0] },
                prefixActions: witness.prefixActions, cycleActions: witness.cycleActions))
        case .traversalContext: throw ExplorationError.refinementUnavailable(.traversalContext)
        case .viewOmitted: throw ExplorationError.refinementUnavailable(.viewOmittedSnapshots)
        case .fingerprintOmitted: throw ExplorationError.refinementUnavailable(.fingerprintOmittedSnapshots)
        case .fairnessUnavailable: throw ExplorationError.refinementUnavailable(.fairnessUnavailable)
        case .noFairBehavior: throw ExplorationError.refinementUnavailable(.noFairBehavior)
        case .satisfied: return nil
        case .pending: throw ExplorationError.configurationMismatch
        }
    }
}

extension StateMachine {
    /// Checks each refinement claim the model makes against `graph`, which holds the model's reachable states.
    public func refinementFailures(in graph: inout ReachabilityGraph<Self>, checking: Set<Property> = Set(Property.allCases))
        throws -> [Property: RefinementFailure<Snapshot, Action>] {
        let refinements = GraphRefinements(graph)
        try _visitRefinements(checking: checking, refinements)
        graph = refinements.graph
        return refinements.failures
    }
}

/// Checks each refinement claim a model hands over against this graph.
private final class GraphRefinements<Machine: StateMachine>: _RefinementVisitor {
    var graph: ReachabilityGraph<Machine>
    var failures: [Machine.Property: RefinementFailure<Machine.Snapshot, Machine.Action>] = [:]

    init(_ graph: ReachabilityGraph<Machine>) { self.graph = graph }

    func visit<Abstract: StateMachine>(_ property: Machine.Property, initialMachines: [Abstract],
                                       abstractBehavior: ModelBehavior,
                                       mapping: (Machine.Snapshot) throws -> Abstract) throws {
        if let failure = try graph._checkRefinement(property, initialMachines: initialMachines,
                                                     abstractBehavior: abstractBehavior, mapping: mapping) {
            failures[property] = failure
        }
    }
}

/// Typed observations for the temporal judge. Explore and SimulationControl supply their own
/// numbered rows and enabledness. Both submit exactly the same quantified temporal question.
struct ClaimRows<Machine: StateMachine>: Sendable {
    let topology: StateGraph
    let snapshots: [Machine.Snapshot]
    let actions: [Machine.Action]
    let redirects: Set<Int>
    let fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]
    let enabledness: [[Bool]]?
    var checker: TemporalGraphAdapter<Int, Machine.Action, Int>?

    typealias Report = TemporalAnalysis<Machine.Snapshot, Machine.Action?>
    typealias Condition = TemporalCondition<@Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool>

    mutating func evaluateClaim(
        _ condition: Condition, prior: Report? = nil, safety: FiniteSafety<Machine.Snapshot>? = nil,
        receipt: FiniteSafetyReceipt, traversalDependent: Bool = false,
        viewOmittedSnapshots: Bool = false, fingerprintOmittedSnapshots: Bool = false, fairnessAvailable: Bool = true
    ) throws -> (analysis: Report?, trace: Trace) {
        let boundary = prior?.safetyPrefix
        let empty = Trace(path: [], loop: [], edges: [])
        let requested = TemporalObservations.request(traversal: traversalDependent, hasBoundary: boundary != nil)
        let selected: TemporalCondition<@Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool>
        switch requested {
        case .preserveBoundary: return (prior, empty)
        case .unavailable:
            return (.init(status: .unavailable, reason: .traversalContext), empty)
        case .safetyOnly:
            guard let safety else { throw ExplorationError.configurationMismatch }
            selected = .all(safety.predicates.map { .always($0) })
        case .evaluate: selected = condition
        }
        if checker == nil { checker = try makeChecker() }
        guard let checker else { throw ExplorationError.configurationMismatch }
        let snapshots = self.snapshots
        let breadcrumbs = CheckBreadcrumbs.current
        let indexed = selected.map { predicate -> @Sendable (Int, Int) throws -> Bool in
            { source, target in
                breadcrumbs?.source(source)
                return try predicate(snapshots[source], snapshots[target])
            }
        }
        let answer = try checker.evaluate(indexed, initialStates: topology.initial.map { $0 - 1 },
                                          checkSafetyPrefixes: true, finiteSafety: receipt,
            fairnessAvailable: fairnessAvailable, renderScope: { fairness[$0].name })
        let trace = answer.trace
        let result = answer.report.map(state: { snapshots[$0] }, action: { $0 })
        let decision = TemporalObservations.decision(hasBoundary: boundary != nil, boundaryLength: boundary?.states.count ?? 0,
            hasRetainedSafety: result.safetyPrefix != nil, retainedLength: result.safetyPrefix?.states.count ?? 0,
            satisfiedOrVacuous: result.status == .satisfied || result.status == .vacuous,
            view: viewOmittedSnapshots, fingerprint: fingerprintOmittedSnapshots)
        switch decision {
        case .retainBoundary: return (prior, empty)
        // Only the claim as written has members in the order of its ids; its safety part alone does not.
        case .retainResult: return (requested == .safetyOnly ? result.at(nil) : result, trace)
        case .viewOmitted, .fingerprintOmitted:
            return (.init(status: .unavailable,
                reason: decision == .viewOmitted ? .viewOmittedSnapshots : .fingerprintOmittedSnapshots,
                enabledActions: result.enabledActions, fairComponents: result.fairComponents,
                rejectedComponents: result.rejectedComponents), trace)
        }
    }

    func makeChecker() throws -> TemporalGraphAdapter<Int, Machine.Action, Int> {
        let snapshots = self.snapshots
        let topology = self.topology
        let offsets = topology.offsets
        let actions = self.actions
        let fairness = self.fairness
        let names = Dictionary(uniqueKeysWithValues: Set(actions).map { ($0, String(describing: $0)) })
        let progress: [[Int: Set<Int>]?] = try fairness.map { condition in
            guard let changes = condition.changes else { return nil }
            return try Dictionary(uniqueKeysWithValues: snapshots.indices.map { source in
                (source, Set(try (offsets[source]..<offsets[source + 1]).compactMap { position in
                    try condition.matches(actions[position])
                        && changes(snapshots[source], snapshots[topology.targets[position] - 1]) ? topology.targets[position] - 1 : nil
                }))
            })
        }
        // Enabledness includes the actual transitions that were redirected to representatives.
        let indexedEnabledness = enabledness.map { selected in
            Dictionary(uniqueKeysWithValues: selected.enumerated().map { scope, values in
                (scope, Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.offset, $0.element) }))
            })
        }
        return TemporalGraphAdapter<Int, Machine.Action, Int>(
            graph: topology, actions: actions, redirects: redirects,
            fairness: fairness.indices.map { ($0, fairness[$0].isStrong) },
            matches: { action, scope in fairness[scope].matches(action) },
            changes: { source, target, scope in
                guard let projected = progress[scope] else { return Machine._moves(from: snapshots[source], to: snapshots[target]) }
                return projected[source]?.contains(target) == true
            },
            actionOrder: { names[$0]! < names[$1]! },
            enabledness: indexedEnabledness)
    }
}
