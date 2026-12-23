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
    /// A nil change predicate selects equality of the complete snapshot.
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>]
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>]
    /// For a claim made once for each id, each id as a report shows it, in the order of the claim's conjunction.
    func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]]
    /// `level` is the behavior length: 1 for an initial state, then one per transition.
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property]
    static var invariantProperties: [Property] { get }
    static var reachabilityProperties: [Property] { get }
    static var refinementProperties: [Property] { get }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property]
    func refinementFailures(in graph: inout ReachabilityGraph<Self>, checking: Set<Property>) throws -> [Property: RefinementFailure<Snapshot, Action>]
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
    /// The search in which the view at `view` decides when two states are the same.
    @_documentation(visibility: internal)
    static func _search(
        view: Int, initialOutcomes: InitialEvaluationOutcomes<Self>, maximumStates: Int,
        checking: ModelChecks<Property>, stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Snapshot, Action>],
        emit: (MachineValidationEvent<Self>) throws -> Void) throws -> MachineValidationSummary<Property>
    @_documentation(visibility: internal)
    static func _capture(
        view: Int, initialMachines: [Self], maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool, fairness: [MachineFairnessCondition<Snapshot, Action>],
        observe: (MachineValidationObservation<Self>) throws -> Void) throws -> MachineValidationSummary<Property>
    /// The view's value at `snapshot`, as the TLA+ export writes it.
    @_documentation(visibility: internal)
    func _viewProjection(_ view: Int, of snapshot: Snapshot, atLevel level: Int) throws -> TLAStateProjection
    /// What the compiler proved about swapping the cases of the model's plain enums, read with this machine's
    /// configuration.
    @_documentation(visibility: internal)
    func _valueSymmetryFacts() throws -> ValueSymmetryModelFacts<Property>
}

extension StateMachine {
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
    public static func _search(
        view: Int, initialOutcomes: InitialEvaluationOutcomes<Self>, maximumStates: Int,
        checking: ModelChecks<Property>, stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Snapshot, Action>],
        emit: (MachineValidationEvent<Self>) throws -> Void) throws -> MachineValidationSummary<Property> {
        throw ExplorationError.configurationMismatch
    }
    @_documentation(visibility: internal)
    public static func _capture(
        view: Int, initialMachines: [Self], maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool, fairness: [MachineFairnessCondition<Snapshot, Action>],
        observe: (MachineValidationObservation<Self>) throws -> Void) throws -> MachineValidationSummary<Property> {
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

/// A generated machine whose immutable model parameters are represented by a
/// typed configuration. Cross-model composition uses these compiled outputs;
/// it never rebuilds the referenced model from its source specification.
public struct GeneratedModelFieldIdentity: Hashable, Sendable {
    public let swiftName: String
    public let formalName: String

    public init(swiftName: String, formalName: String) {
        self.swiftName = swiftName
        self.formalName = formalName
    }

    package var sourceName: String {
        guard swiftName.hasPrefix("`"), swiftName.hasSuffix("`") else { return swiftName }
        return String(swiftName.dropFirst().dropLast())
    }
}

public protocol GeneratedModelFields: Sendable {
    static var fieldIdentities: [PartialKeyPath<Self>: GeneratedModelFieldIdentity] { get }
}

/// Supplies the typed configuration's values to a separate formal compiler client.
public protocol GeneratedModelConfiguration: Hashable, GeneratedModelFields {
    static var modelCompilationIdentity: String? { get }
    func formalParameters() throws -> TLAStateProjection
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
}

extension CheckableModel {
    public static var _swiftTLAGateRecorded: Bool { false }
    public static var _swiftTLAGeneratedSwift: (digest: String, build: String, owned: [Any.Type])? { nil }
    public static var _swiftTLADeclaration: (name: String, digest: String)? { nil }
    public static var _swiftTLAValueSymmetry: ValueSymmetryRecord? { nil }
}

/// The plugin extends this type with a property named for the model's module. An
/// unrecorded module has no such property, even if it imports a recorded target for testing.
@_documentation(visibility: internal)
@dynamicMemberLookup
public struct SwiftTLAGateRecord: Sendable {
    public init() {}
    public subscript(dynamicMember module: String) -> [String] { [] }
    public subscript(dynamicMember module: String) -> [String: ValueSymmetryRecord] { [:] }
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
public protocol _PublicActionChecking: GeneratedModelMachine where State: Sendable {
    static func _formalInteractions(_ interactions: [PublicActionExpectation<State, Action>]) throws
        -> [FormalPublicActionContract]
    static func _checkInteractions(_ interactions: [PublicActionExpectation<State, Action>],
                                   configuration: Configuration) throws -> [PublicActionResult]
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

public struct EmptyModelConfiguration: GeneratedModelConfiguration {
    public static let modelCompilationIdentity: String? = nil
    public func formalParameters() throws -> TLAStateProjection { try .init(validating: []) }
    public init() {}
    public static var fieldIdentities: [PartialKeyPath<Self>: GeneratedModelFieldIdentity] { [:] }
}

/// A generated machine that can be linked without binding any model parameters.
public protocol ParameterlessGeneratedModel: ConfiguredGeneratedModel where Configuration == EmptyModelConfiguration {
    static func initialMachines() throws -> [Self]
    static func makeMachine(_ initial: State) throws -> Self
}

extension ParameterlessGeneratedModel {
    public static func initialMachines(configuration: Configuration) throws -> [Self] { try initialMachines() }
    public static func makeMachine(_ initial: State, configuration: Configuration) throws -> Self { try makeMachine(initial) }
}

extension StateMachine {
    public func successor(for action: Action, matching target: Snapshot) throws -> Self? {
        try successors().first { $0.action == action && $0.machine.snapshot == target }?.machine
    }

    /// Follows the recorded action and complete snapshot through the matching successors.
    /// A matching successor can be selected even when a public send would be ambiguous.
    public func replay(_ witness: SafetyCounterexample<Self>) throws -> Self {
        guard let start = witness.trace.first, start.action == nil, start.state == snapshot,
              hasSameConfiguration(as: witness.configurationSource) else {
            throw ExplorationError.replayMismatch(step: 0)
        }
        var current = self
        for step in witness.transitions {
            guard let action = step.action,
                  let next = try current.successor(for: action, matching: step.after) else {
                throw ExplorationError.replayMismatch(step: step.id)
            }
            current = next
        }
        return current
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

fileprivate struct WitnessTopology<Action: Sendable>: Sendable {
    var offsets: [Int]
    var targets: [Int]
    var actions: [Action]
    var branches: [Int: ObservedBranchEvidence] = [:]
}

/// Collects a numbered graph and the checking findings from `MachineValidator`'s events.
/// State numbers are the search's own: discovery order, initial states first.
package struct ReachabilityGraphCapture<Machine: StateMachine> {
    /// How a checked state was first reached. Both fields are nil for an initial state.
    fileprivate struct Arrival: Sendable {
        let source: Int?
        let action: Machine.Action?
    }

    /// A finding that can end a decisive run: a checked arrival, or a deadlocked state.
    fileprivate enum Finding {
        case arrival(Machine.Snapshot, Arrival, [SafetyViolation<Machine.Property>])
        case deadlock(state: Int)
    }

    fileprivate private(set) var ids: [Machine.Snapshot: Int] = [:]
    // The validator already retains representatives while it compares arrivals.
    // Materialize the graph's dense table only after traversal releases that storage.
    fileprivate func orderedSnapshots() -> [Machine.Snapshot] {
        guard let first = ids.keys.first else { return [] }
        var result = Array(repeating: first, count: ids.count)
        for (snapshot, id) in ids { result[id] = snapshot }
        return result
    }

    fileprivate private(set) var initialIDs: [Int] = []
    fileprivate private(set) var targets: [Int] = []
    fileprivate private(set) var actions: [Machine.Action] = []
    /// Edge positions of each source seen so far; sources after the last one with edges have none yet.
    fileprivate private(set) var offsets: [Int] = [0]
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
    /// The actual discovery edge for each numbered representative, retained for interrupted reports with goals.
    private var discoveryArrivals: [Arrival]?

    package init(retainingPartialFindings: Bool = false) {
        discoveryArrivals = retainingPartialFindings ? [] : nil
    }

    package mutating func observe(_ event: MachineValidationEvent<Machine>) throws {
        switch event {
        case .state(let id, let snapshot, let initial, let predecessor, let action):
            guard id == ids.count, ids.updateValue(id, forKey: snapshot) == nil else {
                throw ExplorationError.configurationMismatch
            }
            discoveryArrivals?.append(.init(source: predecessor, action: action))
            if initial { initialIDs.append(id) }
        case .edge(let source, let action, let target):
            guard (0..<ids.count).contains(source), (0..<ids.count).contains(target),
                  source >= offsets.count - 1 else {
                throw ExplorationError.configurationMismatch
            }
            while offsets.count <= source { offsets.append(targets.count) }
            targets.append(target)
            actions.append(action)
        case .invariantFailure(let property, let snapshot, let predecessor, let action):
            let arrival = Arrival(source: predecessor, action: action)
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
            if temporalProbeWitnesses[property] == nil {
                temporalProbeWitnesses[property] = (snapshot, .init(source: predecessor, action: action))
            }
        case .deadlock(let state):
            guard (0..<ids.count).contains(state) else { throw ExplorationError.configurationMismatch }
            deadlocked.append(state)
            currentArrival = nil
            lastViolation = .deadlock(state: state)
        case .reachability(let property, let snapshot, let predecessor, let action):
            let arrival = Arrival(source: predecessor, action: action)
            goalStates[property, default: []].insert(snapshot)
            if goalWitnesses[property] == nil { goalWitnesses[property] = (snapshot, arrival) }
            if arrivals.index(forKey: snapshot) == nil { arrivals[snapshot] = arrival }
            lastGoal = .arrival(snapshot, arrival, [])
        case .evaluationFailure(_, let action, let reason):
            if firstEvaluationFailure == nil { firstEvaluationFailure = .init(action: action, reason: reason) }
        }
    }

    /// Offsets for every captured state: a state not yet expanded has no edges.
    fileprivate var completedOffsets: [Int] {
        var completed = offsets
        while completed.count <= ids.count { completed.append(targets.count) }
        return completed
    }

    fileprivate func witnessTopology(excluding redirected: Set<Int>, branches: [Int: ObservedBranchEvidence] = [:])
        -> WitnessTopology<Machine.Action> {
        let offsets = completedOffsets
        guard !redirected.isEmpty else { return .init(offsets: offsets, targets: targets, actions: actions, branches: branches) }
        var result = WitnessTopology<Machine.Action>(offsets: [0], targets: [], actions: [])
        for source in 0..<ids.count {
            for position in offsets[source]..<offsets[source + 1] where !redirected.contains(position) {
                if let evidence = branches[position] { result.branches[result.targets.count] = evidence }
                result.targets.append(targets[position])
                result.actions.append(actions[position])
            }
            result.offsets.append(result.targets.count)
        }
        return result
    }

    fileprivate func trace(to finding: Finding, excluding redirected: Set<Int>, observing evidence: ValidationBranchEvidence? = nil) throws
        -> (steps: [(action: Machine.Action?, state: Machine.Snapshot)], branches: [Int: ObservedBranchEvidence]) {
        let topology = witnessTopology(excluding: redirected, branches: evidence?.edges ?? [:])
        let goal: Int
        let final: (action: Machine.Action, state: Machine.Snapshot)?
        switch finding {
        case .deadlock(let state):
            goal = state
            final = nil
        case .arrival(let snapshot, let arrival, _):
            guard let source = arrival.source, let action = arrival.action else { return ([(nil, snapshot)], [:]) }
            goal = source
            final = (action, snapshot)
        }
        guard let found = try shortestTrace(offsets: topology.offsets, targets: topology.targets,
            initial: initialIDs, goal: goal) else { throw ExplorationError.traceTargetNotReachable }

        let snapshots = orderedSnapshots()
        var steps: [(action: Machine.Action?, state: Machine.Snapshot)] = [(nil, snapshots[found.start])]
        var branches: [Int: ObservedBranchEvidence] = [:]
        for edge in found.edges {
            if let evidence = topology.branches[edge] { branches[steps.count] = evidence }
            steps.append((topology.actions[edge], snapshots[topology.targets[edge]]))
        }
        if let final {
            if let evidence = evidence?.decisiveArrival { branches[steps.count] = evidence }
            steps.append((final.action, final.state))
        }
        return (steps, branches)
    }

    fileprivate func partialFindings() throws -> ReachabilityGraph<Machine>.PartialFindings {
        guard let discoveryArrivals else { return (goals: [:], temporalSafety: [:]) }
        let snapshots = orderedSnapshots()
        func paths(_ findings: [Machine.Property: (snapshot: Machine.Snapshot, arrival: Arrival)]) throws
            -> ReachabilityGraph<Machine>.ArrivalPaths {
            try findings.mapValues { witness in
                // Follow actual discovery edges to the final checked arrival, even when
                // VIEW redirected other edges or the terminal state was excluded.
                var path = [(action: witness.arrival.action, state: witness.snapshot)]
                var arrival = witness.arrival
                var upperBound = discoveryArrivals.count
                while let source = arrival.source {
                    guard source >= 0, source < upperBound, arrival.action != nil else {
                        throw ExplorationError.configurationMismatch
                    }
                    arrival = discoveryArrivals[source]
                    path.append((arrival.action, snapshots[source]))
                    upperBound = source
                }
                guard arrival.action == nil else { throw ExplorationError.configurationMismatch }
                return path.reversed()
            }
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
        _ emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property>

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
    private let initialIDs: [Int]
    private let offsets: [Int]
    private let targets: [Int]
    private let actions: [Machine.Action]
    private let witnessEdges: WitnessTopology<Machine.Action>
    private let arrivals: [Machine.Snapshot: ReachabilityGraphCapture<Machine>.Arrival]
    public let safetyViolations: [Machine.Snapshot: [SafetyViolation<Machine.Property>]]
    /// States with no executable successor, before constraint filtering or check selection.
    public let deadlockedStates: Set<Machine.Snapshot>
    public let reachabilityResults: [Machine.Property: ReachabilityOutcome<Machine.Snapshot>]
    package let reachabilityTargets: [Machine.Property: Set<Machine.Snapshot>]
    public private(set) var refinementFailures: [Machine.Property: RefinementFailure<Machine.Snapshot, Machine.Action>] = [:]
    private var refinementUnavailableReasons: [Machine.Property: NativeRefinementUnavailableReason] = [:]
    public private(set) var temporalResults: [Machine.Property: TemporalAnalysis<Machine.Snapshot, Machine.Action?>] = [:]
    private var checker: LivenessChecker<Int, Machine.Action, Int>?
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
        switch RefinementSearch.evidenceSelection(hasFailure: failure != nil, hasSpecificReason: reason != nil, scopeLimited: scope != nil) {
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

    private var refinementScope: RefinementSearch.Scope {
        RefinementSearch.scopeLimit(traversal: checkingContextAccess?.mayDependOnTraversal == true,
            view: viewOmittedSnapshots, fingerprint: fingerprintOmittedSnapshots)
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
            (snapshots[source], (offsets[source]..<offsets[source + 1]).map { (actions[$0], snapshots[targets[$0]]) })
        })
    }

    package var stateCount: Int { snapshots.count }
    package var edgeCount: Int { targets.count }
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
                try body(snapshots[source], actions[position], snapshots[targets[position]])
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
        { checking, stopOnViolation, stopOnReachability, fairness, emit in
            try MachineValidator.run(initialMachines: initialMachines, maximumStates: maximumStates,
                checking: checking, stopOnViolation: stopOnViolation,
                stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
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
        let pathProperties = checking.properties.subtracting(Machine.invariantProperties).subtracting(Machine.refinementProperties)
        var capture = ReachabilityGraphCapture<Machine>(retainingPartialFindings: onPartialFindings != nil && !pathProperties.isEmpty)
        let summary: MachineValidationSummary<Machine.Property>
        do {
            summary = try search(checking.retainingGraph, stopOnViolation, stopOnReachability != nil, scopes) {
                try capture.observe($0)
            }
        } catch let limit as ObservedNativeStateLimit {
            if let onPartialFindings { onPartialFindings(try capture.partialFindings()) }
            throw limit
        }
        let decisiveFingerprint = summary.stateComparison == .fingerprint64
            && (summary.completion == .decisiveViolation || summary.completion == .decisiveReachability)
        guard TemporalEvidence.identityIsValid(required: decisiveFingerprint, available: summary.identityEvidence != nil) else {
            throw ExplorationError.configurationMismatch
        }
        switch summary.completion {
        case .exhausted:
            return .exhausted(try Self(machine: initialMachine, capture: capture, checking: checking,
                behavior: behavior, fairness: scopes, enabledness: summary.fairnessEnabledness,
                fairnessFailure: fairnessFailure ?? summary.fairnessFailure, identityEvidence: summary.identityEvidence,
                checkingContextAccess: summary.checkingContextAccess, stateComparison: summary.stateComparison,
                searchIdentity: summary.searchIdentity))
        case .evaluationFailure(let reason):
            // A failing step ends the run; the error names the action, as the step itself throws it.
            if let failure = capture.firstEvaluationFailure { throw failure }
            throw reason
        case .decisiveViolation:
            guard let finding = capture.lastViolation else { throw ExplorationError.configurationMismatch }
            let violations: [SafetyViolation<Machine.Property>]
            switch finding {
            case .arrival(_, _, let failures): violations = failures
            case .deadlock: violations = [.deadlock]
            }
            let path = try capture.trace(to: finding, excluding: summary.identityEvidence?.redirectedEdges ?? [],
                observing: summary.branchEvidence)
            var witness = SafetyCounterexample<Machine>(violations: violations, trace: path.steps, checking: checking,
                                                        configurationSource: initialMachine)
            if case .deadlock = finding {
                witness.admission = .admitted
            } else if let admission = summary.decisiveArrivalExclusion {
                witness.admission = admission
            }
            witness.locations = Machine.authoredBranchLocations
            witness.branchEvidence = path.branches
            witness.branchIDs = path.branches.compactMapValues { $0.yields.first(where: \.retained)?.arm }
            if let onPartialFindings { onPartialFindings(try capture.partialFindings()) }
            return .counterexample(witness)
        case .decisiveReachability:
            guard let finding = capture.lastGoal else { throw ExplorationError.configurationMismatch }
            return .goal(try capture.trace(to: finding, excluding: summary.identityEvidence?.redirectedEdges ?? []).steps)
        }
    }

    package init(
        machine: Machine, capture: ReachabilityGraphCapture<Machine>,
        checking: ModelChecks<Machine.Property>, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        enabledness: [[Bool]]?, fairnessFailure: (any Error)? = nil,
        identityEvidence: ValidationIdentityEvidence? = nil, checkingContextAccess: NativeCheckingContextAccess? = nil,
        stateComparison: NativeStateComparison, searchIdentity: NativeSearchIdentity) throws {
        guard !capture.initialIDs.isEmpty else { throw ExplorationError.noInitialStates }
        guard TemporalEvidence.identityIsValid(required: stateComparison == .fingerprint64 || searchIdentity != .fullSnapshot,
            available: identityEvidence != nil) else { throw ExplorationError.configurationMismatch }
        if let enabledness {
            guard enabledness.count == fairness.count,
                  enabledness.allSatisfy({ $0.count == capture.ids.count }) else {
                throw ExplorationError.configurationMismatch
            }
        }
        self.machine = machine
        let snapshots = capture.orderedSnapshots()
        self.snapshots = snapshots
        ids = capture.ids
        initialIDs = capture.initialIDs
        offsets = capture.completedOffsets
        targets = capture.targets
        actions = capture.actions
        witnessEdges = capture.witnessTopology(excluding: identityEvidence?.redirectedEdges ?? [])
        self.searchIdentity = searchIdentity
        self.stateComparison = stateComparison
        viewOmittedSnapshots = searchIdentity == .view && identityEvidence?.omittedSnapshots == true
        fingerprintOmittedSnapshots = stateComparison == .fingerprint64 && identityEvidence?.omittedSnapshots == true
        self.checkingContextAccess = checkingContextAccess
        arrivals = capture.arrivals
        var violations = capture.violations
        if checking.checkDeadlock {
            for state in capture.deadlocked { violations[snapshots[state], default: []].append(.deadlock) }
        }
        safetyViolations = violations
        deadlockedStates = Set(capture.deadlocked.map { snapshots[$0] })
        let goals = Set(Machine.reachabilityProperties).intersection(checking.properties)
        reachabilityTargets = Dictionary(uniqueKeysWithValues: goals.map { ($0, capture.goalStates[$0] ?? []) })
        let missing: ReachabilityOutcome<Machine.Snapshot> = switch TemporalEvidence.missingGoal(
            traversal: checkingContextAccess?.mayDependOnTraversal == true, view: viewOmittedSnapshots, fingerprint: fingerprintOmittedSnapshots) {
        case .unreachable: .unreachable
        case .view: .notReachedWithinView
        case .traversal: .notReachedWithinTraversal
        }
        reachabilityResults = Dictionary(uniqueKeysWithValues: goals.map { property in
            (property, capture.goalWitnesses[property].map { .reached($0.snapshot) } ?? missing)
        })
        self.checking = checking
        self.behavior = behavior
        selectedFairness = fairness
        fairnessEnabledness = enabledness
        self.fairnessFailure = fairnessFailure
        let properties = try machine.temporalProperties(checking: checking.properties)
        for (property, recorded) in capture.temporalProbeWitnesses where properties[property] != nil {
            let trace = try capture.trace(to: .arrival(recorded.snapshot, recorded.arrival, []),
                excluding: identityEvidence?.redirectedEdges ?? [])
            temporalResults[property] = .init(status: .violated, reason: .violatingSafetyPrefix,
                safetyPrefix: .init(states: trace.steps.map(\.state), actions: trace.steps.dropFirst().map(\.action),
                    isOutsideRetainedGraph: true))
        }
        var temporalChecker: LivenessChecker<Int, Machine.Action, Int>?
        let traversalDependent = checkingContextAccess?.mayDependOnTraversal == true
        for (property, condition) in properties {
            let boundary = temporalResults[property]?.safetyPrefix
            let requested = TemporalEvidence.request(traversal: traversalDependent, hasBoundary: boundary != nil)
            let selected: TemporalCondition<@Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool>
            switch requested {
            case .preserveBoundary: continue
            case .unavailable:
                temporalResults[property] = .init(status: .unavailable, reason: .traversalContext)
                continue
            case .safetyOnly: selected = .all(condition.safetyPredicates.map { .always($0) })
            case .evaluate: selected = condition
            }
            let checker: LivenessChecker<Int, Machine.Action, Int>
            if let temporalChecker {
                checker = temporalChecker
            } else {
                checker = try fairnessFailure == nil ? self.temporalChecker() : livenessChecker(fairness: [], enabledness: nil)
                temporalChecker = checker
            }
            let snapshots = snapshots
            let initialIDs = initialIDs
            let indexed = selected.map { predicate -> @Sendable (Int, Int) throws -> Bool in
                { source, target in try predicate(snapshots[source], snapshots[target]) }
            }
            let result = try checker.analyze(indexed, initialStates: initialIDs, checkSafetyPrefixes: true,
                fairnessAvailable: fairnessFailure == nil, renderScope: { fairness[$0].name })
                .map(state: { snapshots[$0] }, action: { $0 })
            let decision = TemporalEvidence.decision(hasBoundary: boundary != nil, boundaryLength: boundary?.states.count ?? 0,
                hasRetainedSafety: result.safetyPrefix != nil, retainedLength: result.safetyPrefix?.states.count ?? 0,
                satisfiedOrVacuous: result.status == .satisfied || result.status == .vacuous,
                view: viewOmittedSnapshots, fingerprint: fingerprintOmittedSnapshots)
            switch decision {
            case .retainBoundary: continue
            // Only the claim as written has members in the order of its ids; its safety part alone does not.
            case .retainResult: temporalResults[property] = requested == .safetyOnly ? result.at(nil) : result
            case .viewOmitted, .fingerprintOmitted:
                temporalResults[property] = .init(status: .unavailable,
                    reason: decision == .viewOmitted ? .viewOmittedSnapshots : .fingerprintOmittedSnapshots,
                    enabledActions: result.enabledActions, fairComponents: result.fairComponents,
                    rejectedComponents: result.rejectedComponents)
            }
        }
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
        guard let found = try shortestTrace(offsets: witnessEdges.offsets, targets: witnessEdges.targets,
            initial: initialIDs, goal: goal) else {
            throw ExplorationError.traceTargetNotReachable
        }
        var path: [(action: Machine.Action?, state: Machine.Snapshot)] = [(nil, snapshots[found.start])]
        path += found.edges.map { (witnessEdges.actions[$0], snapshots[witnessEdges.targets[$0]]) }
        if let boundary { path.append(boundary) }
        return path
    }

    /// A graph state, a violating state, or a goal witness.
    private func isReported(_ snapshot: Machine.Snapshot) -> Bool {
        ids.index(forKey: snapshot) != nil || safetyViolations.index(forKey: snapshot) != nil
            || reachabilityResults.values.contains(.reached(snapshot))
    }
}

/// A checked fair lasso whose prefix and one closed traversal matched public execution.
/// Fairness is relative to the original check's selected scopes. Nil actions in the witness are formal stutters.
public struct PublicFairCycleReplayEvidence<Machine: PublicDispatchMachine>: Sendable {
    public let machine: Machine
    public let witness: FairLassoWitness<Machine.Snapshot, Machine.Action?>
    public let fairness: [CheckReport<Machine>.FairnessScope]

    fileprivate init(machine: Machine, witness: FairLassoWitness<Machine.Snapshot, Machine.Action?>,
                     fairness: [CheckReport<Machine>.FairnessScope]) {
        self.machine = machine
        self.witness = witness
        self.fairness = fairness
    }
}

extension ReachabilityGraph where Machine: PublicDispatchMachine {
    /// Replays the checked fair prefix and one cycle on the supplied machine, including the closing edge.
    /// Returns nil when a fair cycle or its enabledness evidence is unavailable. Explicit actions call public `step`.
    public func replayFairCycle(for property: Machine.Property, from start: Machine) throws -> PublicFairCycleReplayEvidence<Machine>? {
        guard let analysis = temporalResults[property], analysis.status == .violated,
              analysis.reason == .violatingFairLasso, let witness = analysis.witness, fairnessFailure == nil,
              selectedFairness.isEmpty || fairnessEnabledness != nil else { return nil }
        let current = try replayConcreteLasso(witness, from: start)
        return .init(machine: current, witness: witness, fairness: selectedFairness.map(CheckReport<Machine>.FairnessScope.init))
    }

    /// Validates complete snapshots and action labels for a prefix and one closed traversal.
    package func replayConcreteLasso(
        _ witness: FairLassoWitness<Machine.Snapshot, Machine.Action?>, from start: Machine
    ) throws -> Machine {
        // A0 → B1 → terminal A2 looks cyclic under VIEW. Require the complete closing snapshot and replay the closing edge.
        // [Compiler invariants](../../SwiftTLACompiler/README.md#concrete-replay)
        guard !witness.prefix.isEmpty, let cycleStart = witness.cycle.first,
              witness.prefixActions.count == witness.prefix.count - 1,
              !witness.cycleActions.isEmpty, witness.cycleActions.count == witness.cycle.count - 1,
              witness.prefix.last == cycleStart, witness.cycle.last == cycleStart else {
            throw CounterexampleReplayError.malformedTrace(step: 0)
        }
        var current = start
        let prefix = witness.prefixActions.count
        try current.replaySteps(configuration: machine, count: 1 + prefix + witness.cycleActions.count,
                                hasCommand: { $0 > 0 }, action: { _, index in
            index <= prefix ? witness.prefixActions[index - 1] : witness.cycleActions[index - prefix - 1]
        }, applying: { machine, action, _ in try machine.step(action) }) { machine, _, _, index in
            let expected = index <= prefix ? witness.prefix[index] : witness.cycle[index - prefix]
            return machine.snapshot == expected
        }
        return current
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

    package mutating func temporalChecker() throws -> LivenessChecker<Int, Machine.Action, Int> {
        if let fairnessFailure { throw fairnessFailure }
        if let checker { return checker }
        let checker = try livenessChecker(fairness: selectedFairness, enabledness: fairnessEnabledness)
        self.checker = checker
        return checker
    }

    private func livenessChecker(
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        enabledness: [[Bool]]?) throws -> LivenessChecker<Int, Machine.Action, Int> {
        let snapshots = snapshots
        let (offsets, targets, actions) = (witnessEdges.offsets, witnessEdges.targets, witnessEdges.actions)
        let names = Dictionary(uniqueKeysWithValues: Set(actions).map { ($0, String(describing: $0)) })
        let progress: [[Int: Set<Int>]?] = try fairness.map { condition in
            guard let changes = condition.changes else { return nil }
            return try Dictionary(uniqueKeysWithValues: snapshots.indices.map { source in
                (source, Set(try (offsets[source]..<offsets[source + 1]).compactMap { position in
                    try condition.matches(actions[position])
                        && changes(snapshots[source], snapshots[targets[position]]) ? targets[position] : nil
                }))
            })
        }
        // Enabledness includes the actual transitions that were redirected to representatives.
        let indexedEnabledness = enabledness.map { selected in
            Dictionary(uniqueKeysWithValues: selected.enumerated().map { scope, values in
                (scope, Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.offset, $0.element) }))
            })
        }
        return LivenessChecker<Int, Machine.Action, Int>(
            states: Set(snapshots.indices),
            transitions: Dictionary(uniqueKeysWithValues: snapshots.indices.map { source in
                (source, (offsets[source]..<offsets[source + 1]).map { position in
                    GraphEdge(source: source, action: actions[position], target: targets[position])
                })
            }),
            fairness: fairness.indices.map { ($0, fairness[$0].isStrong) },
            matches: { action, scope in fairness[scope].matches(action) },
            changes: { source, target, scope in
                guard let projected = progress[scope] else { return snapshots[source] != snapshots[target] }
                return projected[source]?.contains(target) == true
            },
            actionOrder: { names[$0]! < names[$1]! },
            stateOrder: { $0 < $1 },
            enabledness: indexedEnabledness)
    }

    @_documentation(visibility: internal)
    public mutating func _checkRefinement<Abstract: StateMachine>(
        _ property: Machine.Property, initialMachines: [Abstract], abstractBehavior: ModelBehavior = .specification,
        mapping: (Machine.Snapshot) throws -> Abstract
    ) throws -> RefinementFailure<Machine.Snapshot, Machine.Action>? {
        do {
            return try refinementFailure(initialMachines: initialMachines, abstractBehavior: abstractBehavior, mapping: mapping)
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
        let scope = refinementScope
        let (offsets, targets, actions) = (witnessEdges.offsets, witnessEdges.targets, witnessEdges.actions)
        var search = try RefinementSearch.Machine.makeMachine(configuration: .init(
            initialAllowed: initialIDs.map { abstractInitial.contains(projections[$0]) },
            offsets: offsets, targets: targets, projections: numbers, fairnessCount: fairness.count,
            scope: scope, fairnessUnavailable: fairnessFailure != nil))
        var checker: LivenessChecker<Int, Machine.Action, Int>?
        var fairnessWitness: FairLassoWitness<Int, Machine.Action?>?
        while search.state.phase != .done {
            let state = search.state
            switch state.phase {
            case .initials:
                try search.step(.scanInitial)
            case .edges:
                try Task.checkCancellation()
                try search.step(.scanEdge)
            case .probing:
                let allowed = try abstractSuccessors(mapped[state.source])[projections[targets[state.edge]]] != nil
                try search.step(.answerTransition(allowed: allowed))
            case .fairness:
                try Task.checkCancellation()
                if checker == nil {
                    // Enabledness includes all abstract successors, even targets absent from the concrete graph.
                    for abstract in mapped { _ = try abstractSuccessors(abstract) }
                    checker = try temporalChecker()
                }
                guard let checker else { throw ExplorationError.configurationMismatch }
                let condition = fairness[state.condition]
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
                try search.step(.answerFairness(holds: fairnessWitness == nil))
            case .fairBehavior:
                guard let checker else { throw ExplorationError.configurationMismatch }
                try search.step(.answerFairBehavior(exists: checker.hasFairBehavior(initialStates: initialIDs)))
            case .done:
                break
            }
        }
        let result = search.state
        switch result.verdict {
        case .initialFailure:
            return .initialState(snapshots[initialIDs[result.initial]])
        case .transitionFailure:
            return .transition(source: snapshots[result.source], action: actions[result.edge],
                target: snapshots[targets[result.edge]])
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
