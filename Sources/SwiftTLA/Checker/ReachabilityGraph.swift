public typealias MachineFairnessCondition<State, Action> = (
    name: String, isStrong: Bool, matches: @Sendable (Action) -> Bool,
    changes: (@Sendable (State, State) throws -> Bool)?
)

/// Generated transition semantics shared by application execution and exploration.
public protocol StateMachine: Sendable {
    /// The authored root of this transition relation. A standalone handwritten
    /// machine without a root can be explored but cannot be borrowed by a model.
    associatedtype SystemModel = Never
    associatedtype Identity: Hashable, Sendable
    associatedtype Action: Hashable, Sendable
    associatedtype Property: Hashable, CaseIterable, Sendable

    /// Complete execution state, including compiler-owned control state.
    var snapshot: Identity { get }
    func hasSameConfiguration(as other: Self) -> Bool
    /// Explicit conversions used by independent validation and export.
    func formalProjection(of snapshot: Identity) throws -> TLAStateProjection
    /// Returns false when capture should use the ordinary validated projection.
    @_documentation(visibility: internal)
    func _visitFormalProjection<Sink: _NativeProjectionSink>(of snapshot: Identity, into sink: inout Sink) throws -> Bool
    /// Reconstructs an independently sampled initial state at the formal JSON boundary.
    func selectedInitialMachine(from formalJSON: TLAJSONStateProjection) throws -> Self?
    @_documentation(visibility: internal)
    static var _actionLocations: [String: AuthoredBranchLocation] { get }
    @_documentation(visibility: internal)
    func _recordedConfiguration() throws -> TLAStateProjection?
    @_documentation(visibility: internal)
    func _recordedAction(_ call: FormalActionCall) throws -> Action?
    @_documentation(visibility: internal)
    func _recordedTurn(_ action: Action?, from before: Identity?, to after: Identity) throws -> RecordedTurn?
    static var authoredBranchLocations: [Int: AuthoredBranchLocation] { get }
    /// Build-time declaration ranges for authored invariants that have source metadata.
    static var authoredInvariantLocations: [Property: AuthoredBranchLocation] { get }
    var configurationForReport: String? { get }
    /// The bound a check put on each of the model's dictionary members, by name: `["devices": 3]`. Empty for a model
    /// without one.
    var copyBounds: [String: Int] { get }
    /// The largest capacity of a wire of a model with wires, which bounds every queue. Nil without a wire.
    static var wireQueueCapacity: Int? { get }
    func describeEffects(arrivingAt snapshot: Identity) throws -> [String]
    func describeForReport(_ snapshot: Identity) throws -> String
    /// The state at `snapshot` field by field, as a check report shows it: each field's name and its value as Swift
    /// prints it, in the order of `describeForReport`.
    func describeFieldsForReport(_ snapshot: Identity) throws -> [(name: String, value: String)]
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
    /// The source, successor and the observations bound to this occurrence.
    /// Supply nil only when there is no transition constraint.
    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { get }
    static var hasStateConstraintForReport: Bool? { get }
    /// The names of the model's `@Constraint` properties, in source order. Empty when the machine names none.
    static var stateConstraintNames: [String] { get }
    /// The names of the model's `@ActionConstraint` methods, in source order. Empty when the machine names none.
    static var actionConstraintNames: [String] { get }
    func assumptionsHold() throws -> Bool
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool
    /// A nil change predicate selects `_moves`.
    func fairnessConditions() throws -> [MachineFairnessCondition<Identity, Action>]
    /// Whether a step from `before` to `after` is a move for fairness: it changes the state other than the requests
    /// each turn clears first, or it makes a request. A step that only clears the requests of the step before changes
    /// nothing (the export's `moves`). By default, any change of the snapshot.
    @_documentation(visibility: internal)
    static func _moves(from before: Identity, to after: Identity) -> Bool
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Identity, Identity) throws -> Bool>]
    @_documentation(visibility: internal)
    func _temporalBindings(checking: Set<Property>) throws -> [Property: _TemporalBinding<Identity>]
    /// For a claim made once for each id, each id as a report shows it, in the order of the claim's conjunction.
    func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]]
    /// `level` is the behavior length: 1 for an initial state, then one per transition.
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property]
    static var invariantProperties: [Property] { get }
    static var reachabilityProperties: [Property] { get }
    static var refinementProperties: [Property] { get }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property]
    /// Hands each selected refinement claim to `visitor`, which checks it.
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws
    func successors() throws -> [(action: Action, machine: Self)]
    /// Finds a successor of an application action by its complete execution snapshot.
    func successor(for action: Action, matching target: Identity) throws -> Self?
    /// Whether `action` is an input, not one of the model's inside steps. An inside step named as an input is refused
    /// without running anything.
    @_documentation(visibility: internal)
    static func _isInput(_ action: Action) -> Bool
    /// Grounded action invocations, including disabled ones, in generated order.
    func actionCandidates() throws -> [Action]
    /// An authored observation reads the concrete exploration level.
    static var readsCheckingLevel: Bool { get }
    /// Forward the supplied cursor only to the selected physical operation.
    @_documentation(visibility: internal)
    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws
    /// Whether this declaration requires action validity at a probed arrival.
    @_documentation(visibility: internal)
    static var _checksArrivalEvaluation: Bool { get }
    /// The model's declaration name and a digest of its checked model, as the TLA+ export names them.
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
    func _fairnessGroupConditions(_ group: Int) throws -> [MachineFairnessCondition<Identity, Action>]
    /// Hands the view at `view` to `visitor`: what makes two states the same under it, and how to show that value.
    @_documentation(visibility: internal)
    static func _visitView(_ view: Int, _ visitor: some _ViewVisitor<Self>) throws
    /// The view's value at `snapshot`, as the TLA+ export writes it.
    @_documentation(visibility: internal)
    func _viewProjection(_ view: Int, of snapshot: Identity, atLevel level: Int) throws -> TLAStateProjection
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
                                       mapping: (Machine.Identity) throws -> Abstract) throws
}

extension StateMachine {
    /// A model whose every action is an input.
    @_documentation(visibility: internal)
    public static func _isInput(_: Action) -> Bool { true }

    static func takesFairMove(_ condition: MachineFairnessCondition<Identity, Action>,
                              action: Action, from source: Identity, to target: Identity) throws -> Bool {
        guard condition.matches(action) else { return false }
        return try projectedFairMove(condition, from: source, to: target)
    }

    static func projectedFairMove(_ condition: MachineFairnessCondition<Identity, Action>,
                                  from source: Identity, to target: Identity) throws -> Bool {
        try condition.changes?(source, target) ?? _moves(from: source, to: target)
    }

    @_documentation(visibility: internal)
    public static func _moves(from before: Identity, to after: Identity) -> Bool { before != after }

    /// A machine the compiler wrote no facts for swaps nothing.
    @_documentation(visibility: internal)
    public func _valueSymmetryFacts() throws -> ValueSymmetryModelFacts<Property> { .unknown }

    /// Hand-written machines already supply independent closures. Macro-generated
    /// machines preserve the common getter and give the judge its checked selectors.
    @_documentation(visibility: internal)
    public func _temporalBindings(checking: Set<Property>) throws -> [Property: _TemporalBinding<Identity>] {
        let conditions = try temporalProperties(checking: checking)
        guard !conditions.isEmpty else { return [:] }
        let ids = try temporalPropertyIds(checking: Set(conditions.keys))
        return Dictionary(uniqueKeysWithValues: conditions.map { property, condition in
            (property, (condition.bound(), ids[property]))
        })
    }

    /// A machine whose claims are each made once.
    public func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]] { [:] }

    @_documentation(visibility: internal)
    public static var _checksArrivalEvaluation: Bool { false }

    @_documentation(visibility: internal)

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
    public func describeEffects(arrivingAt snapshot: Identity) throws -> [String] { [] }
    public static var _actionLocations: [String: AuthoredBranchLocation] { [:] }

    public func _recordedConfiguration() throws -> TLAStateProjection? { nil }
    public func _recordedAction(_ call: FormalActionCall) throws -> Action? { nil }
    public func _recordedTurn(_ action: Action?, from before: Identity?, to after: Identity) throws -> RecordedTurn? { nil }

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
    public func _fairnessGroupConditions(_ group: Int) throws -> [MachineFairnessCondition<Identity, Action>] {
        throw ExplorationError.unknownFairnessGroup(group)
    }
    @_documentation(visibility: internal)
    public static func _visitView(_ view: Int, _ visitor: some _ViewVisitor<Self>) throws {
        throw ExplorationError.unknownView(view)
    }
    @_documentation(visibility: internal)
    public func _viewProjection(_ view: Int, of snapshot: Identity, atLevel level: Int) throws -> TLAStateProjection {
        throw ExplorationError.unknownView(view)
    }

    /// A machine that does not name its fields shows its whole state as one field, `state`.
    public func describeFieldsForReport(_ snapshot: Identity) throws -> [(name: String, value: String)] {
        [(name: "state", value: try describeForReport(snapshot))]
    }

    @_documentation(visibility: internal)
    public func _visitFormalProjection<Sink: _NativeProjectionSink>(of snapshot: Identity, into sink: inout Sink) throws -> Bool { false }
}

/// A model `#check` can check: a model of its own (`ModelDefinition`) or a model with members (`SystemMemberModel`).
/// Its machine is the one the checker explores.
public protocol CheckableModel: _AuthoredStepAssertions {
    associatedtype _SwiftTLACheckerSubject: StateMachine where _SwiftTLACheckerSubject.SystemModel == Self
    @_documentation(visibility: internal)
    static var _checkerSubject: _SwiftTLACheckerSubject.Type { get }
    @_documentation(visibility: internal)
    static var _swiftTLAGeneratedSwift: (digest: String, build: String, owned: [Any.Type])? { get }
    @_documentation(visibility: internal)
    static var _swiftTLADeclaration: (name: String, digest: String)? { get }
    /// What the SwiftTLAGate plugin's reading of the whole module proved about swapping the model's values. The macro
    /// sees one declaration, so a model that names a type declared elsewhere gets its facts from here.
    @_documentation(visibility: internal)
    static var _boundReduction: _ModelReduction<Self>? { get }
    /// Why the model has no check of its own: an action takes a value only its holder sends.
    @_documentation(visibility: internal)
    static var _swiftTLASentByHolder: String? { get }
}

/// Resolve an associated type through its protocol witness. Applications can
/// declare their own nested Subject, and an inferred witness can be internal.
@_documentation(visibility: internal)
public typealias _CheckedSubject<Owner: CheckableModel> = Owner._SwiftTLACheckerSubject

extension CheckableModel {
    public static var _swiftTLAGeneratedSwift: (digest: String, build: String, owned: [Any.Type])? { nil }
    public static var _swiftTLADeclaration: (name: String, digest: String)? { nil }
    public static var _boundReduction: _ModelReduction<Self>? { nil }
    public static var _swiftTLAValueSymmetry: ValueSymmetryRecord? { _boundReduction?.symmetry }
    package static var _comparisonInput: (path: String, digest: String)? { _boundReduction?.comparison }
    package static var _untranslatedSwift: _UntranslatedSwift? { _boundReduction?.untranslated }
    public static var _swiftTLASentByHolder: String? { nil }
}

/// What `#check` needs for a model whose actions run Swift the export cannot translate: where to write what that Swift
/// did (the results module beside the exported TLA+, `UntranslatedResults`), those actions' TLA+ names and Swift
/// methods, and the model's module as its build compiled it, for the purity scan.
@_documentation(visibility: internal)
public struct _UntranslatedSwift: Sendable {
    package let results: String
    package let actions: [String]
    /// `Model.method`, as Swift names them in the module.
    package let methods: [String]
    package let module: String
    package let sources: [String]
    /// The public header folders of the C modules the module's dependencies bring.
    package let includes: [String]

    public init(results: String, actions: [String], methods: [String], module: String, sources: [String],
                includes: [String]) {
        self.results = results
        self.actions = actions
        self.methods = methods
        self.module = module
        self.sources = sources
        self.includes = includes
    }
}

/// The checked declaration and its value-reduction proof travel together.
/// A macro that resolved a standalone model can execute without the plugin.
/// It gets no reduction in that case, and cannot supply one to `#check`.
@_documentation(visibility: internal)
public struct _ModelReduction<Owner>: Sendable {
    public let declaration: (name: String, digest: String)
    public let symmetry: ValueSymmetryRecord?

    package let comparison: (path: String, digest: String)?
    /// What `#check` needs when some actions run Swift the export cannot translate.
    package let untranslated: _UntranslatedSwift?

    public init(name: String, digest: String, symmetry: ValueSymmetryRecord?, comparison: (path: String, digest: String)? = nil,
                untranslated: _UntranslatedSwift? = nil) {
        self.comparison = comparison
        self.untranslated = untranslated
        self.declaration = (name, digest)
        self.symmetry = symmetry
    }

    /// A standalone leaf may run without the plugin. At the check site, distinguish its
    /// optional proof from the concrete one supplied by the target that declares the model.
    public static func _requireGate(_ proof: Self) -> Self { proof }

    @available(*, unavailable, message: "Add the SwiftTLAGate plugin to the target that declares the model before using #check.")
    public static func _requireGate(_ proof: Self?) -> Self { fatalError("Missing SwiftTLAGate binding") }

    /// The target supplies a more specific overload for the exact source
    /// signature. An unbound model never gets a default reduction.
    public static func resolving(_ signature: Any) -> Self? { nil }

    /// An owner the macro could not check alone requires a concrete reduction.
    /// Only the plugin's matching typed overload can supply it.
    @available(*, unavailable, message: "This model needs whole-target validation. Add the SwiftTLAGate plugin to its target.")
    public static func resolving(_ signature: Any) -> Self { fatalError("Missing SwiftTLAGate binding") }
}

/// The public types chosen by an executable model declaration.
public protocol ModelDefinition: CheckableModel, GeneratedModelMachine, Hashable, GeneratedModelFields where _SwiftTLACheckerSubject == Self {}

public protocol GeneratedModelMachine: StateMachine {
    associatedtype Configuration: GeneratedModelConfiguration = EmptyModelConfiguration
    associatedtype Effects: Sendable = Never
    /// The machines a check starts from: every legal start of `configuration`, or a random sample of them when
    /// `sampled` and the model draws its starts from random subsets.
    @_documentation(visibility: internal)
    static func _starts(configuration: Configuration, sampled: Bool) throws -> [Self]
    /// Whether the model draws its starts from random subsets, so a simulation can sample them.
    @_documentation(visibility: internal)
    static var _samplesStarts: Bool { get }
    /// The compiler identified a raw enabledness dependency in this leaf.
    @_documentation(visibility: internal)
    static var _needsPendingSource: Bool { get }
}

extension GeneratedModelMachine {
    @_documentation(visibility: internal)
    public static func _starts(configuration: Configuration, sampled: Bool) throws -> [Self] {
        throw ExplorationError.missingStartImplementation(model: Self._modelDeclarationName)
    }
    @_documentation(visibility: internal)
    public static var _samplesStarts: Bool { false }
    @_documentation(visibility: internal)
    public static var _needsPendingSource: Bool { false }
}

/// A generated machine whose model declares public-action expectations (`Expect`).
@_documentation(visibility: internal)
public protocol _PublicActionChecking: PublicDispatchMachine, Equatable, GeneratedModelFields {
    /// A public action observes declared values, independently of frames and queued effects.
    static func _sameFields(_ lhs: Self, _ rhs: Self) -> Bool
    /// The model's public state as TLA+ values, for the expectation's formal contract.
    static func _interactionProjection(_ state: Self) throws -> TLAStateProjection
    /// The action as a TLA+ call, for the expectation's formal contract.
    static func _interactionCall(for action: Action) throws -> FormalActionCall
    /// A machine that starts at `state`, which the checker sends the expected action to.
    static func _interactionMachine(_ state: Self, configuration: Configuration) throws -> Self
}

/// A member needs only the legal starts for its configuration. Composed
/// machines have those starts without a flat generated state constructor.
@_documentation(visibility: internal)
public protocol _ConfiguredStarts: StateMachine {
    associatedtype Configuration: GeneratedModelConfiguration
    static func initialMachines(configuration: Configuration) throws -> [Self]
    static func _memberStarts(configuration: Configuration, binding: SystemLinkReference.Start, checking: inout _FixedConfiguration?) throws -> [Self]
}

public protocol ConfiguredGeneratedModel: _ConfiguredStarts, GeneratedModelMachine {
    init(validating initial: Self, configuredWith configuration: Configuration) throws
}

/// A generated machine that can be linked without binding any model parameters.
public protocol ParameterlessGeneratedModel: ConfiguredGeneratedModel where Configuration == EmptyModelConfiguration {
    static func initialMachines() throws -> [Self]
    init(validating initial: Self) throws
}

// An unsupported machine cannot recover a root by running all its initializers.
extension StateMachine {
    @_documentation(visibility: internal)
    public static func _recordedInitial(_ projection: TLAStateProjection) throws -> Self? { nil }
}

extension _ConfiguredStarts {
    public static func _memberStarts(configuration: Configuration, binding _: SystemLinkReference.Start, checking _: inout _FixedConfiguration?) throws -> [Self] {
        try initialMachines(configuration: configuration)
    }
    @_documentation(visibility: internal)
    public static func _recordedInitial(_ projection: TLAStateProjection, configuration: Configuration) throws -> Self? { nil }
}

extension ParameterlessGeneratedModel {
    public static func initialMachines(configuration: Configuration) throws -> [Self] { try initialMachines() }
    public init(validating initial: Self, configuredWith _: Configuration) throws { try self.init(validating: initial) }
}

extension StateMachine {
    public func successor(for action: Action, matching target: Identity) throws -> Self? {
        var match: Self?
        _ = try visitSuccessors(for: action) { candidate in
            guard candidate.snapshot == target else { return true }
            match = candidate
            return false
        }
        return match
    }

    /// Checks the selected properties and optional deadlocks from this machine's current snapshot.
    /// Exceeding the state budget throws `ExplorationError.stateLimitExceeded`.
    public func check(properties: Set<Property>, checkDeadlock: Bool, maximumStates: Int) throws -> NativeCheckResult<Self> {
        try ReachabilityGraph.check(initialMachines: [self], maximumStates: maximumStates,
            checking: ModelChecks(properties: properties, checkDeadlock: checkDeadlock))
    }

    public func selectedInitialMachine(from formalJSON: TLAJSONStateProjection) throws -> Self? { nil }

    // A named but missing predicate must reach the admission diagnostic.
    public static var hasActionConstraint: Bool { _actionConstraint != nil || !actionConstraintNames.isEmpty }

    public func satisfiesStateConstraint() throws -> Bool {
        try satisfiesStateConstraint(reading: .observation)
    }

    public func satisfiesActionConstraint(to successor: Self, reading query: _AuthoredCursor.Query = .observation) throws -> Bool {
        if let allows = Self._actionConstraint { return try allows(self, successor, query) }
        let names = Self.actionConstraintNames
        guard names.isEmpty else {
            throw ExplorationError.missingActionConstraintImplementation(model: Self._modelDeclarationName, names: names)
        }
        return true
    }

    public func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        try violatedInvariants(checking: checking, atLevel: level, reading: .observation)
    }

    public func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] {
        try matchedReachabilityProperties(checking: checking, reading: .observation)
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
    case emptyFreezeSelection
    /// The key path at this zero-based position does not identify a declared model field.
    case undeclaredFreezeField(index: Int)
    case duplicateFreezeField(String)
    /// A handwritten machine declared an action constraint without implementing its predicate.
    case missingActionConstraintImplementation(model: String, names: [String])
    case unknownFairnessGroup(Int)
    case unknownView(Int)
    case missingStartImplementation(model: String)
    case unsupportedSymmetryScope
    case temporalDomainMismatch
    case configurationMismatch
    case traceTargetNotReachable
    /// Zero identifies the starting snapshot. Subsequent indices identify action destinations.
    case replayMismatch(step: Int)
    case refinementUnavailable(NativeRefinementUnavailableReason)
    case undeclaredReachabilityProperty(String)
    case unsupportedValidationProperty(String)
    case unsupportedActionSampling
}

/// A concrete state or edge that does not satisfy its declared abstraction.
public enum RefinementFailure<State: Hashable & Sendable, Action: Hashable & Sendable>: Equatable, Sendable {
    case initialState(State)
    case fairness(scope: String, witness: FairLassoWitness<State, Action?>)
    case transition(source: State, action: Action, target: State)
}

public enum ReachabilityOutcome<Identity: Hashable & Sendable>: Equatable, Sendable {
    case reached(Identity)
    /// Exhaustion without a match within the selected constraints and with no known omissions.
    case unreachable
    /// The check found no match and VIEW omitted at least one complete snapshot.
    case notReachedWithinView
    /// The check found no match in a traversal scoped by fingerprint collisions, level reads or a global freeze.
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
    private enum Path: Sendable {
        case checked([(action: Machine.Action?, state: Machine.Identity)], [Int: TurnReceipt])
        case sampled([SampledStep<Machine>])
    }
    private let path: Path

    init(violations: [SafetyViolation<Machine.Property>], trace: [(action: Machine.Action?, state: Machine.Identity)],
         checking: ModelChecks<Machine.Property>, configurationSource: Machine, receipts: [Int: TurnReceipt] = [:]) {
        self.violations = violations
        self.checking = checking
        self.configurationSource = configurationSource
        path = .checked(trace, receipts)
    }

    init(violations: [SafetyViolation<Machine.Property>], sampled: [SampledStep<Machine>],
         checking: ModelChecks<Machine.Property>, configurationSource: Machine) {
        self.violations = violations
        self.checking = checking
        self.configurationSource = configurationSource
        path = .sampled(sampled)
    }

    public var trace: [(action: Machine.Action?, state: Machine.Identity)] {
        switch path {
        case .checked(let steps, _): steps
        case .sampled(let steps): steps.map { (action: $0.action, state: $0.state) }
        }
    }

    func entry(at index: Int) -> (action: Machine.Action?, state: Machine.Identity) {
        switch path {
        case .checked(let steps, _): steps[index]
        case .sampled(let steps): (steps[index].action, steps[index].state)
        }
    }

    /// The original sampled path, including any decisive successor outside the admitted graph.
    public var sampledTrace: [SampledStep<Machine>]? {
        guard case .sampled(let steps) = path else { return nil }
        return steps
    }

    package var turnReceipts: [Int: TurnReceipt] {
        switch path {
        case .checked(_, let receipts): return receipts
        case .sampled(let steps):
            var receipts: [Int: TurnReceipt] = [:]
            for (index, step) in steps.enumerated() { receipts[index] = step.receipt }
            return receipts
        }
    }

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
        -> [(action: Machine.Action?, state: Machine.Identity)]? { reached[property] }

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

/// A retained search can publish only evidence consistent with its own observations.
package enum GraphEvidenceError: Error, Equatable, Sendable {
    case rowsSealed
    case missingGraph
    case invalidTopology
    case inconsistentArrival
    case mismatchedDiscovery
    case invalidBoundary
    case incompleteObservation
    case unexpectedCompletion
    case missingIdentityEvidence
    case inconsistentFairness
    case missingWitness
    case repeatedSample(slot: Int)
}

/// A small, immutable publication. Only a borrow of the finished evidence crosses the
/// projection boundary. Two projections resume independent values of the same checker.
package final class CheckedGraph<Machine: StateMachine> {
    private let evidence: CheckedEvidence<Machine>

    let actorRows: RunEvidence<Machine>.Rows?

    fileprivate init(_ evidence: consuming CheckedEvidence<Machine>, sharingActorRows: Bool) throws {
        if sharingActorRows {
            actorRows = try .init(graph: evidence.topology, discovery: evidence.discovery, values: evidence.snapshots,
                                  ids: evidence.indexedStates(), actions: evidence.actions, receipts: evidence.turnReceipts)
        } else {
            actorRows = nil
        }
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
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>],
        fairnessFailure: (any Error)? = nil, summary: MachineValidationSummary<Machine.Property>
    ) throws -> ReachabilityGraph<Machine> {
        guard summary.completion == .exhausted else { throw GraphEvidenceError.unexpectedCompletion }
        return try .init(machine: machine, starts: starts, rows: self, checking: checking, behavior: behavior,
            fairness: fairness, firstFairVisit: summary.firstFairVisit,
            fairnessFailure: fairnessFailure ?? summary.fairnessFailure, identityEvidence: summary.identityEvidence,
            dependsOnLevel: summary.dependsOnLevel, stateComparison: summary.stateComparison,
            searchIdentity: summary.searchIdentity)
    }

}

/// A retained search has one owner. Before publication the visitor can record concrete
/// arrivals, including an excluded candidate. After publication only value observations remain.
struct CheckedEvidence<Machine: StateMachine>: ~Copyable {
    private(set) var topology = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    private var columns = CheckedColumns<Machine.Identity, Machine.Action>()
    fileprivate private(set) var continuation: (checker: CheckerRun, claim: ClaimID)?

    init() {}

    func representative(_ id: Int) -> Machine.Identity { columns.states[id] }
    fileprivate var visits: [Int: Int] { columns.visits }

    private var rows: PhysicalRows? = .init()
    // Retained graph positions are one-based, including parallel equal moves.
    fileprivate private(set) var turnReceipts: [Int: TurnReceipt] = [:]
    private var incomingReceipt: TurnReceipt?
    fileprivate private(set) var choices: [Int: ChoiceReceipt] = [:]
    private var repeats: [Int: Int] = [:]

    mutating func close(_ source: Int) throws {
        guard rows != nil else { throw GraphEvidenceError.rowsSealed }
        try rows!.close(source)
    }

    private mutating func seal(complete: Bool) throws {
        guard let writer = rows.take() else { throw GraphEvidenceError.rowsSealed }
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
                                      ordinal: repeats[slot] ?? 1, choice: choices[slot], at: (slot, row.visit),
                                      receipt: turnReceipts[slot])
        }
    }

    consuming func finish(_ engine: borrowing CheckerRun, discovery: Discovery, redirects: Set<Int>,
                          question: ClaimID?, sharingActorRows: Bool) throws -> CheckedGraph<Machine> {
        if rows != nil { try seal(complete: false) }
        let graph = topology
        guard columns.redirects.count == redirects.count, redirects.allSatisfy({ columns.redirects[$0] != nil }) else {
            throw GraphEvidenceError.inconsistentArrival
        }
        guard discovery.count == graph.count else { throw GraphEvidenceError.mismatchedDiscovery }
        guard engine.waitingClaim == (question?.number ?? 0) else {
            throw ComposedRefusal(action: "inconsistent pending temporal claim")
        }
        var roots = 0
        for target in 0..<discovery.count {
            let arrival = try discovery.predecessor(target)
            if let (source, slot) = arrival {
                guard source >= 0, source < target, !redirects.contains(slot - 1),
                      EngineGraphs.connects(slot, from: source + 1, to: target + 1, in: graph) else {
                    throw GraphEvidenceError.mismatchedDiscovery
                }
            } else {
                guard graph.initial.indices.contains(roots), graph.initial[roots] == target + 1 else {
                    throw GraphEvidenceError.mismatchedDiscovery
                }
                roots += 1
            }
        }
        guard roots == graph.initial.count else { throw GraphEvidenceError.mismatchedDiscovery }
        if let question {
            guard engine.searchedAll, roots > 0, question.number == 1, claims.count == conditions.count,
                  !claims.isEmpty else { throw GraphEvidenceError.incompleteObservation }
            continuation = (copy engine, question)
        }
        // An exhaustive check ranks retained witnesses by the claim's order.
        // Partial results instead need the earliest concrete occurrence.
        if !engine.searchedAll {
            // With no admitted roots the checker has already confirmed these
            // concrete starts. There is no unresolved fair suffix to rank.
            for claim in confirmedStarts { firstPrefix[claim] = temporalProbeWitnesses[claim] }
            temporalProbeWitnesses = firstPrefix
        }
        firstPrefix.removeAll()
        self.discovery = discovery
        return try CheckedGraph(self, sharingActorRows: sharingActorRows)
    }

    fileprivate func indexedStates() throws -> [Machine.Identity: Int] {
        var index: [Machine.Identity: Int] = [:]
        index.reserveCapacity(snapshots.count)
        for (number, state) in snapshots.enumerated() {
            guard index.updateValue(number, forKey: state) == nil else { throw GraphEvidenceError.invalidTopology }
        }
        return index
    }

    fileprivate var snapshots: [Machine.Identity] { columns.states }
    fileprivate var actions: [Machine.Action] { columns.moves }
    fileprivate var initialIDs: [Int] { topology.initial.map { $0 - 1 } }
    fileprivate private(set) var discovery = Discovery()
    // Admission binds an occurrence to its physical row only after the Checker answers.
    // Exclusions and redirections remain candidate evidence, never accepted moves.
    private struct Rejection {
        let leaf: Int
        let level: Int
        let source: Int
        let target: Int
        let slot: Int?
    }
    private var failures: [Machine.Property: Rejection] = [:]
    private var readings: [Machine.Property: TemporalReadings] = [:]
    private var rejected: [(property: Machine.Property, leaf: Int, move: Bool, level: Int)] = []
    private var siblings: [(Machine.Property, TemporalReadings)] = []

    mutating func retainSiblings(_ readings: TemporalReadings, of property: Machine.Property) {
        siblings.append((property, readings))
    }

    mutating func reject(_ property: Machine.Property, leaf: Int, move: Bool, level: Int) {
        rejected.append((property, leaf, move, level))
    }

    func rejectedLeaf(_ property: Machine.Property) -> Int? {
        rejected.first { $0.property == property }?.leaf
    }

    /// Keep the failed leaf with the occurrence. The first concrete prefix and the
    /// ranked boundary can name different members of the same quantified claim.
    fileprivate typealias Probe = (snapshot: Machine.Identity, arrival: Arrival, visit: Int, leaf: Int)

    /// Keep a single occurrence until we know whether this search completes.
    /// Only a failure preceding all fair siblings may decide a partial run.
    private var firstPrefix: [Machine.Property: Probe] = [:]

    mutating func observePrefix(_ property: Machine.Property, leaf: Int, snapshot: Machine.Identity,
                                predecessor: Int?, action: Machine.Action?) {
        guard firstPrefix[property] == nil else { return }
        let arrival = Arrival(source: predecessor, action: action, occurrence: pendingMove, receipt: incomingReceipt)
        firstPrefix[property] = (snapshot, arrival, currentVisit, leaf)
    }

    /// The arrival now has a committed slot. Fold by declaration and breadth-first rank.
    /// The judge sorts equal-source moves by action and target, stably on parallel ties.
    private mutating func bindFinite(state: Int, from source: Int? = nil, slot: Int?) {
        for (claim, observation) in siblings {
            readings[claim, default: .init()].admit(observation, state: state, move: slot)
        }
        for failure in rejected {
            let from = failure.move ? (source ?? state) : state
            if let old = failures[failure.property] {
                var earlier = false
                if let previous = old.slot, let slot, failure.move, from == old.source {
                    let lhs = String(describing: columns.moves[slot - 1])
                    let rhs = String(describing: columns.moves[previous - 1])
                    earlier = lhs == rhs ? state < old.target : lhs < rhs
                }
                guard TemporalOrder.prefersArrival(leaf: failure.leaf, level: failure.level, source: from,
                    overLeaf: old.leaf, overLevel: old.level, overSource: old.source, earlierMove: earlier) else { continue }
            }
            failures[failure.property] = Rejection(leaf: failure.leaf, level: failure.level, source: from,
                target: state, slot: failure.move ? slot : nil)
        }
    }

    fileprivate func finiteReceipt(for property: Machine.Property) throws -> FiniteSafetyReceipt {
        var receipt = FiniteSafetyReceipt()
        if let values = readings[property] { receipt.readings = values }
        guard let chosen = failures[property] else { return receipt }
        var trace = try prefix(endingAt: chosen.source - 1)
        if let slot = chosen.slot {
            guard columns.redirects[slot - 1] == nil,
                  EngineGraphs.connects(slot, from: chosen.source, to: chosen.target, in: topology)
            else { throw GraphEvidenceError.invalidTopology }
            trace = Trace(path: trace.path + [chosen.target], loop: [], edges: trace.edges + [slot])
        }
        receipt.failure = (chosen.leaf, trace)
        return receipt
    }

    private var pendingMove = 0
    private var currentVisit = 0
    func boundaryVisit(for property: Machine.Property) -> Int? { temporalProbeWitnesses[property]?.visit }

    /// The authored checker selected this arrival. Check its receipt against the
    /// concrete observation before saving the independent visit and replay data.
    mutating func bindBoundary(_ selected: [BoundaryReceipt], snapshot: Machine.Identity,
                               predecessor: Int?, action: Machine.Action?) throws {
        guard !rejected.isEmpty else { return }
        guard selected.count == claims.count else { throw GraphEvidenceError.invalidBoundary }
        for (index, receipt) in selected.enumerated() where receipt.visit == currentVisit {
            let property = claims[index]
            guard receipt.source == (predecessor ?? -1) + 1,
                  let leaf = rejectedLeaf(property), receipt.leaf == leaf + 1 else {
                throw GraphEvidenceError.invalidBoundary
            }
            let arrival = Arrival(source: predecessor, action: action, occurrence: pendingMove, receipt: incomingReceipt)
            temporalProbeWitnesses[property] = (snapshot, arrival, currentVisit, leaf)
        }
    }

    var claims: [Machine.Property] = []
    var conditions: [Machine.Property: FiniteSafety<Machine.Identity>] = [:]
    var omittedBindings: [Int: Set<Machine.Action>] = [:]
    var readiness: [RowIdle] = []
    private(set) var confirmedStarts: Set<Machine.Property> = []

    func excludedStart(for property: Machine.Property) -> Machine.Identity? {
        guard let probe = temporalProbeWitnesses[property],
              probe.arrival.source == nil, probe.arrival.action == nil else { return nil }
        return probe.snapshot
    }

    mutating func confirmExcludedStart(_ property: Machine.Property) throws {
        guard let probe = temporalProbeWitnesses[property],
              confirmedStarts.insert(property).inserted else { throw GraphEvidenceError.invalidBoundary }
        if lastViolation == nil {
            lastViolation = .arrival(probe.snapshot, probe.arrival, [.invariant(property)])
        }
    }

    /// How a checked state was first reached. Both fields are nil for an initial state.
    fileprivate struct Arrival: Sendable {
        let source: Int?
        let action: Machine.Action?
        let occurrence: Int
        let receipt: TurnReceipt?
    }

    /// The successful callback's concrete ordinal counts even a constraint exclusion.
    mutating func beginArrival(_ ordinal: Int, host: Int, receipt: TurnReceipt? = nil) {
        incomingReceipt = receipt
        rejected.removeAll(keepingCapacity: true)
        siblings.removeAll(keepingCapacity: true)
        currentVisit = host
        pendingMove = ordinal
        currentArrival = nil
    }

    mutating func admit(_ snapshot: Machine.Identity, id: Int, predecessor: Int?) throws {
        try columns.admit(snapshot, as: .init(number: id + 1))
        if predecessor == nil {
            guard rows != nil else { throw GraphEvidenceError.rowsSealed }
            try rows!.root(id + 1)
            bindFinite(state: id + 1, slot: nil)
        }
    }

    func discovered(_ id: Int, recording index: inout Discovery.Writer?, from source: Int?,
                    on machine: Machine, action: Machine.Action?, choice: RecordedChoice? = nil) throws {
        try index?.append(id: id, source: source, slot: source == nil ? 0 : columns.moves.count,
                          occurrence: pendingMove, receipt: DiscoveryReceipt.encode(
                            machine: machine, action: action, occurrence: pendingMove, choice: choice,
                            target: columns.states[id], receipt: incomingReceipt))
    }

    mutating func retain(_ action: Machine.Action, snapshot: Machine.Identity, redirected: Bool, local: Int,
                         source: Int, target: Int, ordinal: Int, choice: RecordedChoice?) throws {
        guard rows != nil else { throw GraphEvidenceError.rowsSealed }
        guard columns.states.indices.contains(target), columns.states.indices.contains(source) else {
            throw GraphEvidenceError.invalidTopology
        }
        guard redirected || columns.states[target] == snapshot else { throw GraphEvidenceError.inconsistentArrival }
        let slot = try columns.append(action, actual: snapshot, redirected: redirected, visit: pendingMove, keptInRow: local)
        try rows!.append(from: source + 1, to: target + 1, slot: slot)
        if let incomingReceipt { turnReceipts[slot] = incomingReceipt }
        if let choice, !choice.taken.isEmpty {
            choices[slot] = ChoiceReceipt(slot: slot, visit: pendingMove, ordinal: ordinal, script: choice)
        }
        if ordinal > 1 { repeats[slot] = ordinal }
        if !redirected { bindFinite(state: target + 1, from: source + 1, slot: columns.moves.count) }
    }

    /// A finding that can end a decisive run: a checked arrival, or a deadlocked state.
    fileprivate enum Finding {
        case arrival(Machine.Identity, Arrival, [SafetyViolation<Machine.Property>])
        case deadlock(state: Int)
    }

    /// Invariants violated at the first arrival at each state, in the order the machine reports them.
    fileprivate private(set) var violations: [Machine.Identity: [SafetyViolation<Machine.Property>]] = [:]
    fileprivate private(set) var deadlocked: [Int] = []
    fileprivate private(set) var temporalProbeWitnesses: [Machine.Property: Probe] = [:]
    fileprivate private(set) var goalWitnesses: [Machine.Property: (snapshot: Machine.Identity, arrival: Arrival)] = [:]
    fileprivate private(set) var goalStates: [Machine.Property: Set<Machine.Identity>] = [:]
    fileprivate private(set) var arrivals: [Machine.Identity: Arrival] = [:]
    fileprivate private(set) var firstEvaluationFailure: MachineActionEvaluationFailure<Machine.Action>?
    fileprivate private(set) var lastViolation: Finding?
    fileprivate private(set) var lastGoal: Finding?
    /// The arrival whose invariant failures arrive now, and whether it is the first at its state.
    private var currentArrival: (snapshot: Machine.Identity, arrival: Arrival, recorded: Bool)?
    /// Claims bind while the candidate is live, before admission or a decisive reply.
    mutating func record(_ event: MachineValidationEvent<Machine>) {
        switch event {
        case .state, .edge: break
        case .invariantFailure(let property, let snapshot, let predecessor, let action):
            let arrival = Arrival(source: predecessor, action: action, occurrence: pendingMove, receipt: incomingReceipt)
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
            let arrival = Arrival(source: predecessor, action: action, occurrence: pendingMove, receipt: incomingReceipt)
            if currentArrival == nil { lastViolation = .arrival(snapshot, arrival, [.invariant(property)]) }
        case .deadlock(let state):
            deadlocked.append(state)
            currentArrival = nil
            lastViolation = .deadlock(state: state)
        case .reachability(let property, let snapshot, let predecessor, let action):
            let arrival = Arrival(source: predecessor, action: action, occurrence: pendingMove, receipt: incomingReceipt)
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
        try Self.prefix(endingAt: id, discovery: discovery, topology: topology, redirects: columns.redirects.keys)
    }

    fileprivate static func prefix(endingAt id: Int, discovery: Discovery,
                                   topology: StateGraph, redirects: some Collection<Int>) throws -> Trace {
        try discovery.prefix(endingAt: id, root: { topology.initial.contains($0 + 1) },
            edge: { source, slot, target in
                !redirects.contains(slot - 1) && EngineGraphs.connects(slot, from: source + 1, to: target + 1, in: topology)
            })
    }

    fileprivate func trace(to finding: Finding, observing evidence: ValidationBranchEvidence? = nil) throws
        -> (steps: [(action: Machine.Action?, state: Machine.Identity)], branches: [Int: ObservedBranchEvidence],
            prefix: Trace, receipts: [Int: TurnReceipt]) {
        let goal: Int
        let final: (action: Machine.Action, state: Machine.Identity)?
        switch finding {
        case .deadlock(let state):
            goal = state
            final = nil
        case .arrival(let snapshot, let arrival, _):
            guard let source = arrival.source, let action = arrival.action else {
                return ([(nil, snapshot)], [:], Trace(path: [], loop: [], edges: []), [:])
            }
            goal = source
            final = (action, snapshot)
        }
        let prefix = try prefix(endingAt: goal)
        var steps: [(action: Machine.Action?, state: Machine.Identity)] = [(nil, snapshots[prefix.path[0] - 1])]
        var branches: [Int: ObservedBranchEvidence] = [:]
        for edge in prefix.edges {
            if let branch = evidence?.edges[edge - 1] { branches[steps.count] = branch }
            steps.append((actions[edge - 1], snapshots[topology.targets[edge - 1] - 1]))
        }
        if let final {
            if let evidence = evidence?.decisiveArrival { branches[steps.count] = evidence }
            steps.append((final.action, final.state))
        }
        var receipts = turnReceipts.onPath(prefix.edges)
        if case .arrival(_, let arrival, _) = finding, let receipt = arrival.receipt {
            receipts[steps.count - 1] = receipt
        }
        return (steps, branches, prefix, receipts)
    }

    func partialFindings() throws -> ReachabilityGraph<Machine>.PartialFindings {
        var receipts: [Machine.Property: [Int: TurnReceipt]] = [:]
        var goals: ReachabilityGraph<Machine>.ArrivalPaths = [:]
        var probes: ReachabilityGraph<Machine>.ArrivalPaths = [:]
        var ids: [Machine.Property: String] = [:]
        func path(_ property: Machine.Property, _ state: Machine.Identity, _ arrival: Arrival) throws
            -> [(action: Machine.Action?, state: Machine.Identity)] {
            let route = try trace(to: .arrival(state, arrival, []))
            if !route.receipts.isEmpty { receipts[property] = route.receipts }
            return route.steps
        }
        for (property, item) in goalWitnesses {
            goals[property] = try path(property, item.snapshot, item.arrival)
        }
        for (property, item) in temporalProbeWitnesses {
            guard let binding = conditions[property], binding.predicates.indices.contains(item.leaf) else {
                throw GraphEvidenceError.invalidBoundary
            }
            probes[property] = try path(property, item.snapshot, item.arrival)
            ids[property] = binding.id(for: binding.predicates[item.leaf].conjunct)
        }
        return (goals, probes, receipts, ids)
    }
}

/// A reachable graph with native safety and temporal results for one finite configuration.
/// A VIEW limits the graph to the search's representatives. Witnesses use observed concrete edges.
public struct ReachabilityGraph<Machine: StateMachine>: Sendable {
    /// One run of the search: the checks, whether a violation or a goal ends it, the fairness whose
    /// enabledness it records, and the receiver of its events.
    package typealias Search = (
        _ checking: ModelChecks<Machine.Property>, _ stopOnViolation: Bool, _ stopOnReachability: Bool,
        _ fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>],
        _ retaining: Bool, _ observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> (summary: MachineValidationSummary<Machine.Property>, graph: CheckedGraph<Machine>?)

    package typealias ArrivalPaths = [Machine.Property: [(action: Machine.Action?, state: Machine.Identity)]]
    package typealias PartialFindings = (goals: ArrivalPaths, temporalSafety: ArrivalPaths,
        receipts: [Machine.Property: [Int: TurnReceipt]], violatedTemporalIds: [Machine.Property: String])

    package struct CheckObservation {
        package let resolveFairness: ((Machine) throws -> [MachineFairnessCondition<Machine.Identity, Machine.Action>])?
        package let fairnessResolved: (Bool) -> Void
        package let partialFindings: (PartialFindings) -> Void
    }

    private let machine: Machine
    /// Numbered topology: states in discovery order, and the edges of state `s` at
    /// positions `offsets[s]..<offsets[s + 1]` of `targets` and `actions`.
    private let snapshots: [Machine.Identity]
    private let ids: [Machine.Identity: Int]
    private let topology: StateGraph
    private var initialIDs: [Int] { topology.initial.map { $0 - 1 } }
    private var offsets: [Int] { topology.offsets }
    private let actions: [Machine.Action]
    private let redirects: Set<Int>
    private var failedRefinementSlot: [Machine.Property: Int] = [:]
    private let arrivals: [Machine.Identity: CheckedEvidence<Machine>.Arrival]
    private let turnReceipts: [Int: TurnReceipt]
    /// The choices a step made that the author's code names, such as `waiting.first`, by slot: the report's trace
    /// says what each picked.
    private let labelledChoices: [Int: RecordedChoice]
    /// The failing member of each quantified declaration, as bound before exploration.
    package private(set) var violatedTemporalIds: [Machine.Property: String] = [:]
    package private(set) var temporalReceipts: [Machine.Property: [Int: TurnReceipt]] = [:]
    private let discovery: Discovery
    public let safetyViolations: [Machine.Identity: [SafetyViolation<Machine.Property>]]
    /// States with no executable successor, before constraint filtering or check selection.
    public let deadlockedStates: Set<Machine.Identity>
    public let reachabilityResults: [Machine.Property: ReachabilityOutcome<Machine.Identity>]
    package let reachabilityTargets: [Machine.Property: Set<Machine.Identity>]
    public private(set) var refinementFailures: [Machine.Property: RefinementFailure<Machine.Identity, Machine.Action>] = [:]
    private var refinementUnavailableReasons: [Machine.Property: NativeRefinementUnavailableReason] = [:]
    public private(set) var temporalResults: [Machine.Property: TemporalAnalysis<Machine.Identity, Machine.Action?>] = [:]
    private var checker: TemporalGraphAdapter<Int, Machine.Action, Int>?
    package let selectedFairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]
    /// Selected fairness scope, then state number.
    private let firstFairVisit: [[Int]]?
    private let visits: [Int: Int]
    package let fairnessFailure: (any Error)?
    public let checking: ModelChecks<Machine.Property>
    public let behavior: ModelBehavior
    /// State identity used by the search that produced this graph.
    public let searchIdentity: NativeSearchIdentity
    public let stateComparison: NativeStateComparison
    /// Observed successor and action-constraint context access, when captured by this traversal.
    public let dependsOnLevel: Bool
    private let viewOmittedSnapshots: Bool
    /// The compiler certifies the claims selected for symmetry reduction. A later
    /// arbitrary mapping of these representatives has no such certificate.
    private let symmetryOmittedSnapshots: Bool
    /// The fingerprint table merged at least two unequal complete snapshots during this search.
    public let fingerprintOmittedSnapshots: Bool

    package enum RefinementVerdict: Sendable {
        case satisfied
        case violated(RefinementFailure<Machine.Identity, Machine.Action>)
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
        ProjectionReview.scopeLimit(traversal: dependsOnLevel,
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

    public var initialStates: Set<Machine.Identity> { Set(initialIDs.map { snapshots[$0] }) }

    /// Identity-labeled graph edges. VIEW or a fingerprint collision can redirect an edge to a retained representative.
    public var transitions: [Machine.Identity: [(action: Machine.Action, target: Machine.Identity)]] {
        Dictionary(uniqueKeysWithValues: snapshots.indices.map { source in
            (snapshots[source], (offsets[source]..<offsets[source + 1]).map { (actions[$0], snapshots[topology.targets[$0] - 1]) })
        })
    }

    package var stateCount: Int { snapshots.count }
    package var edgeCount: Int { topology.targets.count }
    /// States in discovery order.
    package var states: [Machine.Identity] { snapshots }

    package func contains(_ snapshot: Machine.Identity) -> Bool { ids.index(forKey: snapshot) != nil }

    /// The actions of the edges that leave `snapshot`: the actions possible there. None for a state outside the graph.
    package func actions(leaving snapshot: Machine.Identity) -> ArraySlice<Machine.Action> {
        guard let source = ids[snapshot] else { return [] }
        return actions[offsets[source]..<offsets[source + 1]]
    }

    package func forEachEdge(_ body: (Machine.Identity, Machine.Action, Machine.Identity) throws -> Void) rethrows {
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
                 behavior: ModelBehavior, fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]?) throws {
        try self.init(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
            behavior: behavior, fairness: fairness, search: Self.search(initialMachines, maximumStates: maximumStates))
    }

    package init(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>?,
        behavior: ModelBehavior, fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]?,
        search: Search) throws {
        guard case .exhausted(let graph) = try Self.run(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, behavior: behavior, fairness: fairness, stopOnViolation: false,
            stopOnReachability: nil, search: search) else {
            throw GraphEvidenceError.unexpectedCompletion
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
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]?) throws -> NativeCheckResult<Machine> {
        try check(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
            behavior: behavior, fairness: fairness, search: Self.search(initialMachines, maximumStates: maximumStates))
    }

    package static func check(
        initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Machine.Property>?, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]?,
        search: Search, observation: CheckObservation? = nil) throws -> NativeCheckResult<Machine> {
        switch try run(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
            behavior: behavior, fairness: fairness, stopOnViolation: true, stopOnReachability: nil,
            search: search, observation: observation) {
        case .exhausted(let graph): return .exhausted(graph)
        case .counterexample(let counterexample): return .counterexample(counterexample)
        case .goal: throw GraphEvidenceError.unexpectedCompletion
        }
    }

    package static func reachabilityWitness(initialMachines: [Machine], property: Machine.Property,
                                            maximumStates: Int) throws -> [(action: Machine.Action?, state: Machine.Identity)]? {
        guard Machine.reachabilityProperties.contains(property) else {
            throw ExplorationError.undeclaredReachabilityProperty(String(reflecting: property))
        }
        switch try run(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: .init(properties: [property], checkDeadlock: false), behavior: .initialAndNext,
            fairness: nil, stopOnViolation: false, stopOnReachability: property,
            search: search(initialMachines, maximumStates: maximumStates)) {
        case .exhausted: return nil
        case .goal(let trace): return trace
        case .counterexample: throw GraphEvidenceError.unexpectedCompletion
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
        case goal([(action: Machine.Action?, state: Machine.Identity)])
    }

    private static func run(
        initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Machine.Property>?, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]?,
        stopOnViolation: Bool, stopOnReachability: Machine.Property?, search: Search,
        observation: CheckObservation? = nil) throws -> Ending {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        let initialMachine = try _FixedConfiguration.firstStart(initialMachines)
        let checking = checking ?? ModelChecks(properties: Set(Machine.Property.allCases), checkDeadlock: Machine.checksDeadlock)
        var scopes: [MachineFairnessCondition<Machine.Identity, Machine.Action>] = []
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
            if case .evaluationFailure(let failure) = summary.completion {
                if let partial = summary.partialFindings as? PartialFindings { onPartialFindings?(partial) }
                throw failure
            }
            throw GraphEvidenceError.missingGraph
        }
        let decisiveFingerprint = summary.stateComparison == .fingerprint64
            && (summary.completion == .decisiveViolation || summary.completion == .decisiveReachability)
        guard TemporalObservations.identityIsValid(required: decisiveFingerprint, available: summary.identityEvidence != nil) else {
            throw GraphEvidenceError.missingIdentityEvidence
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
            guard var finding = capture.facts.lastViolation else { throw GraphEvidenceError.missingWitness }
            var admission = summary.decisiveArrivalExclusion
            let violations: [SafetyViolation<Machine.Property>]
            switch finding {
            case .arrival(_, let stop, let failures):
                violations = failures
                // An excluded start cannot end exploration on its own. If a
                // later occurrence stops the same claim, keep its first witness.
                if failures.count == 1, case .invariant(let claim) = failures[0],
                   let first = capture.facts.temporalProbeWitnesses[claim],
                   first.arrival.source == nil,
                   stop.source != nil || first.arrival.occurrence < stop.occurrence {
                    let index = first.arrival.occurrence - 1
                    guard first.arrival.action == nil, initialMachines.indices.contains(index),
                          initialMachines[index].snapshot == first.snapshot else {
                        throw GraphEvidenceError.invalidBoundary
                    }
                    finding = .arrival(first.snapshot, first.arrival, failures)
                    admission = .excludedByStateConstraint
                }
            case .deadlock: violations = [.deadlock]
            }
            let path = try capture.facts.trace(to: finding, observing: summary.branchEvidence)
            var witness = SafetyCounterexample<Machine>(violations: violations, trace: path.steps, checking: checking,
                                                        configurationSource: initialMachine, receipts: path.receipts)
            if case .deadlock = finding {
                witness.admission = .admitted
            } else if let admission {
                witness.admission = admission
            }
            witness.locations = Machine.authoredBranchLocations
            witness.slots = Dictionary(uniqueKeysWithValues: zip(1..., path.prefix.edges))
            let partial = try capture.partialFindings()
            witness.reached = partial.goals
            witness.branchEvidence = path.branches
            witness.branchIDs = path.branches.compactMapValues { $0.yields.first?.arm }
            onPartialFindings?(partial)
            return .counterexample(witness)
        case .decisiveReachability:
            guard let finding = capture.facts.lastGoal else { throw GraphEvidenceError.missingWitness }
            return .goal(try capture.facts.trace(to: finding).steps)
        }
    }

    package init(
        machine: Machine, starts: [Machine], rows capture: CheckedGraph<Machine>,
        checking: ModelChecks<Machine.Property>, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>],
        firstFairVisit: [[Int]]?, fairnessFailure: (any Error)? = nil,
        identityEvidence: ValidationIdentityEvidence? = nil, dependsOnLevel: Bool = false,
        stateComparison: NativeStateComparison, searchIdentity: NativeSearchIdentity) throws {
        guard !capture.facts.initialIDs.isEmpty else { throw ExplorationError.noInitialStates }
        guard TemporalObservations.identityIsValid(required: stateComparison == .fingerprint64 || searchIdentity != .fullSnapshot,
            available: identityEvidence != nil) else { throw GraphEvidenceError.missingIdentityEvidence }
        if let firstFairVisit {
            guard firstFairVisit.count == fairness.count,
                  firstFairVisit.allSatisfy({ $0.count == capture.facts.snapshots.count }) else {
                throw GraphEvidenceError.inconsistentFairness
            }
        }
        self.machine = machine
        let snapshots = capture.facts.snapshots
        self.snapshots = snapshots
        ids = try capture.actorRows?.ids ?? capture.facts.indexedStates()
        topology = capture.facts.topology
        actions = capture.facts.actions
        redirects = identityEvidence?.redirectedEdges ?? []
        self.searchIdentity = searchIdentity
        self.stateComparison = stateComparison
        viewOmittedSnapshots = searchIdentity == .view && identityEvidence?.omittedSnapshots == true
        symmetryOmittedSnapshots = searchIdentity == .symmetry && identityEvidence?.omittedSnapshots == true
        fingerprintOmittedSnapshots = stateComparison == .fingerprint64 && identityEvidence?.fingerprintCollided == true
        self.dependsOnLevel = dependsOnLevel
        turnReceipts = capture.facts.turnReceipts
        labelledChoices = capture.facts.choices.filter { !$0.value.script.labels.isEmpty }.mapValues(\.script)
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
        let missing: ReachabilityOutcome<Machine.Identity> = switch TemporalObservations.missingGoal(
            traversal: dependsOnLevel, view: viewOmittedSnapshots, fingerprint: fingerprintOmittedSnapshots) {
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
        self.firstFairVisit = firstFairVisit
        visits = capture.facts.visits
        self.fairnessFailure = fairnessFailure
        let properties = capture.facts.conditions
        var rows = ClaimRows<Machine>(topology: topology, snapshots: snapshots, actions: actions,
            redirects: redirects, fairness: fairnessFailure == nil ? fairness : [],
            firstFairVisit: fairnessFailure == nil ? firstFairVisit : nil, visits: visits)
        if PendingSource<Machine>.readsBindings {
            rows.bindCompletedRows(omitting: capture.facts.omittedBindings, readiness: capture.facts.readiness)
        }
        let traversalDependent = dependsOnLevel
        var pending = capture.facts.continuation?.checker
        var question = capture.facts.continuation.map { Checker.Output.temporalClaim(number: $0.claim) }
        for property in capture.facts.claims {
            guard pending != nil, let condition = properties[property] else { throw GraphEvidenceError.incompleteObservation }
            let witness = capture.facts.temporalProbeWitnesses[property]
            let boundaryLeaf = witness?.leaf
            var prior: (report: ClaimRows<Machine>.Report, prefix: Trace, receipts: [Int: TurnReceipt])?
            if let witness {
                guard let boundaryLeaf, condition.predicates.indices.contains(boundaryLeaf) else {
                    throw GraphEvidenceError.invalidBoundary
                }
                let route = try capture.facts.trace(to: .arrival(witness.snapshot, witness.arrival, []))
                let report = ClaimRows<Machine>.Report(status: .violated, reason: .violatingSafetyPrefix,
                    safetyPrefix: .init(states: route.steps.map(\.state), actions: route.steps.dropFirst().map(\.action),
                        isOutsideRetainedGraph: true), conjunct: condition.predicates[boundaryLeaf].conjunct)
                prior = (report, route.prefix, route.receipts)
            }
            CheckBreadcrumbs.current?.temporal(property, at: nil)
            let answer = try rows.evaluateClaim(condition, using: &pending!, prior: prior?.report,
                boundaryLeaf: boundaryLeaf, receipt: capture.facts.finiteReceipt(for: property),
                traversalDependent: traversalDependent, viewOmittedSnapshots: viewOmittedSnapshots,
                fingerprintOmittedSnapshots: fingerprintOmittedSnapshots, fairnessAvailable: fairnessFailure == nil)
            var trace = answer.trace
            guard let analysis = answer.analysis else { throw GraphEvidenceError.incompleteObservation }
            guard case .temporalClaim(let number)? = question,
                  capture.facts.claims.indices.contains(number.number - 1), capture.facts.claims[number.number - 1] == property else {
                throw ComposedRefusal(action: "out-of-order temporal claim")
            }
            temporalResults[property] = analysis
            if analysis.status == .violated {
                violatedTemporalIds[property] = condition.id(for: analysis.conjunct)
            }
            if analysis.status == .violated, analysis.safetyPrefix?.isOutsideRetainedGraph != true,
               !turnReceipts.isEmpty {
                temporalReceipts[property] = turnReceipts.onPath(trace.edges)
            }
            let status = analysis.status.authored
            if status != .violated { trace = .init(path: [], loop: [], edges: []) }
            let reply: Checker.StepInput
            if let boundary = analysis.safetyPrefix, boundary.isOutsideRetainedGraph {
                guard let prior, let witness,
                      witness.snapshot == boundary.states.last,
                      witness.arrival.action == boundary.actions.last.flatMap({ $0 }) else {
                    throw GraphEvidenceError.invalidBoundary
                }
                if !prior.receipts.isEmpty { temporalReceipts[property] = prior.receipts }
                trace = prior.prefix
                reply = .checkedPrefix(trace: trace, boundary: witness.visit)
            } else if status == .violated && trace.loop.isEmpty {
                reply = .checkedPrefix(trace: trace, boundary: 0)
            } else {
                reply = .judged(status: status, trace: trace)
            }
            question = try capture.facts.respond(reply, to: &pending!, starts: starts)
            guard let response = try pending?.takeAnswer(), response.0 == number, response.1 == status, response.2 == trace else {
                throw ComposedRefusal(action: "inconsistent temporal response")
            }
        }
        if pending != nil {
            guard case .verdict? = question else { throw ComposedRefusal(action: "missing temporal verdict") }
        }
        if fairnessFailure == nil { checker = rows.checker }
        refinementFailures = try machine.refinementFailures(in: &self, checking: checking.properties)
        checker = nil
    }

    /// A shortest path observed by this traversal, including its initial state.
    /// A checked step can require run-owned context that an application call does not receive.
    public func trace(to target: Machine.Identity) throws -> [(action: Machine.Action?, state: Machine.Identity)] {
        try reportPath(to: target).steps
    }

    package func reportPath(to target: Machine.Identity) throws
        -> (steps: [(action: Machine.Action?, state: Machine.Identity)], receipts: [Int: TurnReceipt]) {
        guard isReported(target) else { throw ExplorationError.traceTargetNotReachable }
        let goal: Int
        var boundary: (action: Machine.Action?, state: Machine.Identity)?
        if let id = ids[target] {
            goal = id
        } else {
            guard let arrival = arrivals[target], let source = arrival.source, let action = arrival.action else {
                return ([(nil, target)], [:])
            }
            goal = source
            boundary = (action, target)
        }
        let route = try CheckedEvidence<Machine>.prefix(endingAt: goal, discovery: discovery, topology: topology, redirects: redirects)
        var path: [(action: Machine.Action?, state: Machine.Identity)] = [(nil, snapshots[route.path[0] - 1])]
        path += route.edges.map { (actions[$0 - 1], snapshots[topology.targets[$0 - 1] - 1]) }
        var receipts = turnReceipts.onPath(route.edges)
        for (index, edge) in route.edges.enumerated() where receipts[index + 1] == nil {
            if let choice = labelledChoices[edge] {
                receipts[index + 1] = TurnReceipt(taken: [], inside: nil, outputs: [], choice: choice)
            }
        }
        if let boundary {
            if let receipt = arrivals[target]?.receipt { receipts[path.count] = receipt }
            path.append(boundary)
        }
        return (path, receipts)
    }

    /// Select among the concrete shortest discovery prefixes. Reports supply their own
    /// presentation order for ties. No claim evaluator or model expansion runs here.
    package func reportedViolation<Rendered>(
        of violation: SafetyViolation<Machine.Property>,
        render: ([(action: Machine.Action?, state: Machine.Identity)], [Int: TurnReceipt]) throws -> Rendered,
        precedes: (Rendered, Rendered) throws -> Bool) throws -> Rendered? {
        var selected: (length: Int, value: Rendered)?
        let targets = violation == .deadlock ? deadlockedStates :
            Set(safetyViolations.compactMap { $0.value.contains(violation) ? $0.key : nil })
        for target in targets {
            let path = try reportPath(to: target)
            if let selected, path.steps.count > selected.length { continue }
            let candidate = try render(path.steps, path.receipts)
            if let best = selected {
                let earlier = try path.steps.count == best.length && precedes(candidate, best.value)
                guard TemporalOrder.prefersReport(length: path.steps.count, over: best.length, earlier: earlier) else { continue }
            }
            selected = (path.steps.count, candidate)
        }
        return selected?.value
    }

    package func refinementTrace(for property: Machine.Property) throws -> [(action: Machine.Action?, state: Machine.Identity)]? {
        switch refinementFailures[property] {
        case .initialState(let snapshot): return [(nil, snapshot)]
        case .transition(let source, _, _):
            guard let slot = failedRefinementSlot[property], let id = ids[source],
                  actions.indices.contains(slot - 1), !redirects.contains(slot - 1),
                  EngineGraphs.connects(slot, from: id + 1, to: topology.targets[slot - 1], in: topology) else {
                throw GraphEvidenceError.invalidTopology
            }
            return try trace(to: source) + [(actions[slot - 1], snapshots[topology.targets[slot - 1] - 1])]
        case .fairness, nil: return nil
        }
    }

    /// A graph state, a violating state, or a goal witness.
    private func isReported(_ snapshot: Machine.Identity) -> Bool {
        ids.index(forKey: snapshot) != nil || safetyViolations.index(forKey: snapshot) != nil
            || reachabilityResults.values.contains(.reached(snapshot))
    }
}

extension ReachabilityGraph {
    package func formalProjection(of snapshot: Machine.Identity) throws -> TLAStateProjection {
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
            redirects: redirects, fairness: selectedFairness, firstFairVisit: firstFairVisit, visits: visits).makeChecker()
        self.checker = checker
        return checker
    }

    @_documentation(visibility: internal)
    public mutating func _checkRefinement<Abstract: StateMachine>(
        _ property: Machine.Property, initialMachines: [Abstract], abstractBehavior: ModelBehavior = .specification,
        mapping: (Machine.Identity) throws -> Abstract
    ) throws -> RefinementFailure<Machine.Identity, Machine.Action>? {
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
        mapping: (Machine.Identity) throws -> Abstract
    ) throws -> RefinementFailure<Machine.Identity, Machine.Action>? {
        var slot: Int?
        return try reviewProjection(initialMachines: initialMachines, abstractBehavior: abstractBehavior,
                                    mapping: mapping, rejectedSlot: &slot)
    }

    private mutating func reviewProjection<Abstract: StateMachine>(
        initialMachines: [Abstract], abstractBehavior: ModelBehavior,
        mapping: (Machine.Identity) throws -> Abstract, rejectedSlot: inout Int?
    ) throws -> RefinementFailure<Machine.Identity, Machine.Action>? {
        let initial = try _FixedConfiguration.firstStart(initialMachines)
        let fairness = abstractBehavior == .specification ? try initial.fairnessConditions() : []
        for (index, machine) in initialMachines.enumerated() {
            guard machine.hasSameConfiguration(as: initial) else { throw ExplorationError.configurationMismatch }
            try _FixedConfiguration.checkStart(machine, first: index == 0)
        }
        let abstractInitial = Set(initialMachines.map(\.snapshot))
        var projectionIDs: [Abstract.Identity: Int] = [:]
        var representatives: [Abstract] = []
        let numbers = try snapshots.map { state in
            let value = try mapping(state)
            guard value.hasSameConfiguration(as: initial) else { throw ExplorationError.configurationMismatch }
            if let id = projectionIDs[value.snapshot] { return id }
            let id = representatives.count
            projectionIDs[value.snapshot] = id
            representatives.append(value)
            return id
        }
        let mapped = representatives
        typealias Row = [Abstract.Identity: Set<Abstract.Action>]
        var successors = [Row?](repeating: nil, count: mapped.count)
        func abstractSuccessors(_ id: Int) throws -> Row {
            if let known = successors[id] { return known }
            let entry = PendingSource(mapped[id])
            var row: Row = [:]
            _ = try entry.machine.visitOccurrences(for: nil, resuming: entry.cursor) { step in
                if step.visible { row[step.successor.snapshot, default: []].insert(step.action) }
                return true
            }
            successors[id] = row
            return row
        }
        // A late query borrows Explore's physical rows. Abstract successors are lazy
        // and include enabled moves whose targets have no concrete representative.
        var run = _ModelRun(model: RetainedClaims(
            initialAllowed: initialIDs.map { abstractInitial.contains(mapped[numbers[$0]].snapshot) },
            offsets: topology.offsets, targets: topology.targets, redirects: redirects, projections: numbers,
            fairnessCount: fairness.count, scope: refinementScope, fairnessUnavailable: fairnessFailure != nil), schedule: _TurnOrder(guarded: false))
        guard run.model.review.validGraph else { throw GraphEvidenceError.invalidTopology }
        var checker: TemporalGraphAdapter<Int, Machine.Action, Int>?
        var fairnessWitness: FairLassoWitness<Int, Machine.Action?>?
        questions: while true {
            try Task.checkCancellation()
            var output: RetainedClaims.Output?
            let accepted = try run.drive(take: _checkingMove,
                          publish: { model in
                guard !model._said.isEmpty else { return }
                guard output == nil, model._said.count == 1 else {
                    throw ComposedRefusal(action: "overlapping refinement questions")
                }
                output = model._said.first
                model._said.removeAll(keepingCapacity: true)
            }, settle: { _, _ in })
            guard accepted, let output else { throw ComposedRefusal(action: "missing refinement answer") }
            switch output {
            case .transition(let source, let slot):
                let target = topology.targets[slot - 1] - 1
                let allowed = try abstractSuccessors(numbers[source])[mapped[numbers[target]].snapshot] != nil
                try _checkingAssertions(_AuthoredAssertions(sites: [])) {
                    try run.model.answerTransition(allowed: allowed, _swiftTLAChoices: nil, _swiftTLAAssertions: $0)
                }
            case .condition(let number):
                let active: TemporalGraphAdapter<Int, Machine.Action, Int>
                if let checker {
                    active = checker
                } else {
                    // Enabledness includes all abstract successors, even targets absent from the concrete graph.
                    for id in mapped.indices { _ = try abstractSuccessors(id) }
                    active = try temporalChecker()
                    checker = active
                }
                let condition = fairness[number]
                let taken = try mapped.indices.map { id in
                    let source = mapped[id].snapshot
                    return Set(try abstractSuccessors(id).compactMap { target, actions in
                        try actions.contains(where: condition.matches)
                            && (condition.changes?(source, target) ?? (source != target)) ? target : nil
                    })
                }
                let enabled = Set(numbers.indices.filter { !taken[numbers[$0]].isEmpty })
                fairnessWitness = try active.fairnessViolation(initialStates: initialIDs,
                    isStrong: condition.isStrong, enabledStates: enabled,
                    takesAction: { source, target in
                        taken[numbers[source]].contains(mapped[numbers[target]].snapshot)
                    })
                try _checkingAssertions(_AuthoredAssertions(sites: [])) {
                    try run.model.answerCondition(holds: fairnessWitness == nil, _swiftTLAChoices: nil, _swiftTLAAssertions: $0)
                }
            case .behavior:
                guard let checker else { throw ComposedRefusal(action: "refinement behavior before a fairness condition") }
                let exists = try checker.hasFairBehavior(initialStates: initialIDs)
                try _checkingAssertions(_AuthoredAssertions(sites: [])) {
                    try run.model.answerBehavior(exists: exists, _swiftTLAChoices: nil, _swiftTLAAssertions: $0)
                }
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
            guard let witness = fairnessWitness else { throw GraphEvidenceError.missingWitness }
            return .fairness(scope: fairness[result.condition].name, witness: .init(
                prefix: witness.prefix.map { snapshots[$0] }, cycle: witness.cycle.map { snapshots[$0] },
                prefixActions: witness.prefixActions, cycleActions: witness.cycleActions))
        case .traversalContext: throw ExplorationError.refinementUnavailable(.traversalContext)
        case .viewOmitted: throw ExplorationError.refinementUnavailable(.viewOmittedSnapshots)
        case .fingerprintOmitted: throw ExplorationError.refinementUnavailable(.fingerprintOmittedSnapshots)
        case .fairnessUnavailable: throw ExplorationError.refinementUnavailable(.fairnessUnavailable)
        case .noFairBehavior: throw ExplorationError.refinementUnavailable(.noFairBehavior)
        case .satisfied: return nil
        case .pending: throw GraphEvidenceError.unexpectedCompletion
        }
    }
}

extension StateMachine {
    /// Checks each refinement claim the model makes against `graph`, which holds the model's reachable states.
    public func refinementFailures(in graph: inout ReachabilityGraph<Self>, checking: Set<Property> = Set(Property.allCases))
        throws -> [Property: RefinementFailure<Identity, Action>] {
        let refinements = GraphRefinements(graph)
        try _visitRefinements(checking: checking, refinements)
        graph = refinements.graph
        return refinements.failures
    }
}

extension SystemClaim {
    /// An authored mapping supplies the target's settings and public state. Each held machine also
    /// keeps its own control and nested queues. Deliveries belong to wires, independently of the
    /// order the two models declare their members.
    public static func refinement<Target: SystemSpecification>(
        _ property: Spec.Property, name: String, swiftName: String, target: SystemSnapshot<Target>.Type,
        behavior: ModelBehavior, roles: [String: String], mapping: @escaping @Sendable (Spec.Model) throws -> Target.Model
    ) -> Self {
        Self(property: property, name: name, kind: .refinement(swiftName: swiftName) { source, visitor in
            let configuration = try Target._refinementConfiguration(of: mapping(source._systemModel()))
            var bounds: [String: Int] = [:]
            for (role, _) in target._systemCopyRoles {
                bounds[role] = source.copyBounds[roles[role] ?? role]
            }
            let initial = try target.initialMachines(configuration: configuration, copies: bounds)
            guard let start = initial.first else { throw ExplorationError.noInitialStates }

            let concrete = Spec.members
            let members = try Target.members.map { member in
                guard let role = roles[member.role],
                      let index = concrete.firstIndex(where: { $0.role == role && $0.isLinked == member.isLinked }),
                      concrete[index].isCopies == member.isCopies,
                      !member.isCopies || concrete[index].copyRoles.first?.model == member.copyRoles.first?.model else {
                    throw ModelCompositionError.invalidRefinementRole(target: member.role, source: roles[member.role])
                }
                return index
            }
            // Validate both directions even when a family has no live copies.
            let wires = Spec.wires
            for wire in Target.wires {
                guard wires.contains(where: {
                    $0.linkedMember == members[wire.linkedMember] && ($0.carried == nil) == (wire.carried == nil)
                }) else {
                    throw ModelCompositionError.unknownWire(member: members[wire.linkedMember], output: wire.carried == nil)
                }
            }
            let starts = start.snapshot.members
            try visitor.visit(property, initialMachines: initial, abstractBehavior: behavior) { snapshot in
                let model = try mapping(SystemSnapshot<Spec>.model(at: snapshot))
                guard Target._refinementConfiguration(of: model) == configuration else {
                    throw ExplorationError.configurationMismatch
                }
                let parts = snapshot.members
                for (index, member) in members.enumerated() {
                    switch (parts[member].base, starts[index].base) {
                    case let (.some(actual), .some(expected)):
                        try checkConfiguration(actual, against: expected)
                    case (nil, nil): break
                    default: throw ModelCompositionError.invalidRefinementRole(target: Target.members[index].role, source: concrete[member].role)
                    }
                }
                if !Target._hasLinkedMembers { return try start._systemStored(model) }
                return try start.project(model, from: snapshot, in: Spec.self, roles: members, sourceMembers: parts)
            }
        })
    }

    private static func checkConfiguration<Member: SystemMemberMachine>(_ member: Member, against target: any SystemMemberMachine) throws {
        guard let target = target as? Member else {
            throw ModelCompositionError.typeMismatch("refinement target", Member.self, type(of: target))
        }
        guard member.hasSameConfiguration(as: target) else { throw ExplorationError.configurationMismatch }
    }
}

/// Checks each refinement claim a model hands over against this graph.
private final class GraphRefinements<Machine: StateMachine>: _RefinementVisitor {
    var graph: ReachabilityGraph<Machine>
    var failures: [Machine.Property: RefinementFailure<Machine.Identity, Machine.Action>] = [:]

    init(_ graph: ReachabilityGraph<Machine>) { self.graph = graph }

    func visit<Abstract: StateMachine>(_ property: Machine.Property, initialMachines: [Abstract],
                                       abstractBehavior: ModelBehavior,
                                       mapping: (Machine.Identity) throws -> Abstract) throws {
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
    let snapshots: [Machine.Identity]
    let actions: [Machine.Action]
    let redirects: Set<Int>
    let fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]
    let firstFairVisit: [[Int]]?
    let visits: [Int: Int]
    var sampledEnabledness: [[Bool]]?
    var sampledMoves: [[Sampling.FairnessFacts.Progress]] = []
    var checker: TemporalGraphAdapter<Int, Machine.Action, Int>?

    var observation: (@Sendable (Int, Int) -> _AuthoredEnabledness.Binding?)?

    mutating func bindCompletedRows(omitting omitted: [Int: Set<Machine.Action>], readiness: [RowIdle] = []) {
        let offsets = topology.offsets
        // New for each projection. Only a local question missing from the
        // physical row creates demand, shared by every selected declaration.
        let demands = PendingMembers<ProjectedRole>()
        observation = { [actions, snapshots] source, target in
            func endpoint(_ index: Int) -> CompletedRow<Machine>.Endpoint {
                .init(snapshot: snapshots[index], actions: actions[offsets[index]..<offsets[index + 1]],
                      omitted: omitted[index] ?? [], readiness: readiness.isEmpty ? nil : readiness[index],
                      demands: demands, row: index)
            }
            return .owned(CompletedRow<Machine>(source: endpoint(source), destination: source == target ? nil : endpoint(target)))
        }
    }

    typealias Report = TemporalAnalysis<Machine.Identity, Machine.Action?>

    mutating func evaluateClaim(
        _ binding: FiniteSafety<Machine.Identity>, using run: inout CheckerRun, prior: Report? = nil,
        boundaryLeaf: Int? = nil, receipt: FiniteSafetyReceipt,
        traversalDependent: Bool = false,
        viewOmittedSnapshots: Bool = false, fingerprintOmittedSnapshots: Bool = false, fairnessAvailable: Bool = true
    ) throws -> (analysis: Report?, trace: Trace) {
        let boundary = prior?.safetyPrefix
        let empty = Trace(path: [], loop: [], edges: [])
        guard (boundary != nil) == (boundaryLeaf != nil) else { throw GraphEvidenceError.invalidBoundary }
        let requested = TemporalObservations.request(traversal: traversalDependent, hasBoundary: boundary != nil,
            leading: boundaryLeaf.map { $0 < binding.leadingCount } ?? false)
        let trace: Trace
        let result: Report
        switch (requested, binding.remaining) {
        case (.preserveBoundary, _): return (prior, empty)
        case (.unavailable, _):
            return (.init(status: .unavailable, reason: .traversalContext), empty)
        case (.safetyOnly, _), (.evaluate, nil):
            // The collected prefix competes only with a raw boundary. A sealed
            // all-safety declaration needs no ranked graph, fair moves or lasso.
            if let failure = receipt.failure {
                guard binding.predicates.indices.contains(failure.leaf) else { throw GraphEvidenceError.invalidBoundary }
                trace = failure.prefix
                result = .init(status: .violated, reason: .violatingSafetyPrefix,
                    safetyPrefix: .init(states: trace.path.map { snapshots[$0 - 1] }, actions: trace.edges.map { actions[$0 - 1] }),
                    conjunct: binding.predicates[failure.leaf].conjunct)
            } else if let prior {
                return (prior, empty)
            } else {
                guard !topology.initial.isEmpty else {
                    return (.init(status: .unavailable, reason: .missingInitialStateIdentity), empty)
                }
                trace = empty
                result = .init(status: .satisfied, reason: .satisfied)
            }
        case (.evaluate, let whole?):
            // A raw failure already decides the suffix. Judge just the earlier
            // siblings, using the original readings and physical row indices.
            let condition = try boundaryLeaf.map { leaf in
                if let failure = receipt.failure, failure.leaf <= leaf { return whole }
                return try binding.earlierSiblings(before: leaf)
            } ?? whole
            let checker: TemporalGraphAdapter<Int, Machine.Action, Int>
            if let existing = self.checker {
                checker = existing
            } else {
                checker = try makeChecker()
                self.checker = checker
            }
            let snapshots = self.snapshots
            let breadcrumbs = CheckBreadcrumbs.current
            let indexed = condition.map { predicate -> _TemporalPredicate<Int> in
                predicate.project(collecting: observation) { source, target in
                    breadcrumbs?.source(source)
                    return (snapshots[source], snapshots[target])
                }
            }
            let answer = try checker.evaluate(bound: indexed, initialStates: topology.initial.map { $0 - 1 },
                                              checkSafetyPrefixes: true, finiteSafety: receipt,
                fairnessAvailable: fairnessAvailable, using: &run, renderScope: { fairness[$0].name })
            trace = answer.trace
            result = answer.report.map(state: { snapshots[$0] }, action: { $0 })
        }
        let retained = receipt.failure
        let decision = TemporalObservations.decision(hasBoundary: boundary != nil, boundaryLength: boundary?.states.count ?? 0,
            leafDifference: (retained?.leaf ?? 0) - (boundaryLeaf ?? 0),
            earlierFairFailure: result.status == .violated && !trace.loop.isEmpty,
            hasRetainedSafety: result.safetyPrefix != nil, retainedLength: result.safetyPrefix?.states.count ?? 0,
            satisfiedOrVacuous: result.status == .satisfied || result.status == .vacuous,
            view: viewOmittedSnapshots, fingerprint: fingerprintOmittedSnapshots)
        switch decision {
        case .retainBoundary: return (prior, empty)
        case .retainResult: return (result, trace)
        case .viewOmitted, .fingerprintOmitted:
            return (.init(status: .unavailable,
                reason: decision == .viewOmitted ? .viewOmittedSnapshots : .fingerprintOmittedSnapshots,
                enabledActions: result.enabledActions, fairComponents: result.fairComponents,
                rejectedComponents: result.rejectedComponents), trace)
        }
    }

    func makeChecker() throws -> TemporalGraphAdapter<Int, Machine.Action, Int> {
        let offsets = topology.offsets
        let names = Dictionary(uniqueKeysWithValues: Set(actions).map { ($0, String(describing: $0)) })
        let enabled: ((Int, Int) -> Bool)?
        if let firstFairVisit {
            enabled = { firstFairVisit[$0][$1] != 0 }
        } else if let sampledEnabledness {
            enabled = { sampledEnabledness[$0][$1] }
        } else {
            enabled = nil
        }
        return try TemporalGraphAdapter<Int, Machine.Action, Int>(
            graph: topology, actions: actions, redirects: redirects,
            fairness: fairness.indices.map { ($0, fairness[$0].isStrong) },
            takes: { slot, source, scope in
                // The raw scan proved every occurrence through its first
                // witness, including omitted arrivals. Slots after a gap use
                // their producer ordinal. Only concrete slots reach this call.
                if let first = firstFairVisit?[scope][source] {
                    guard first != 0 else { return false }
                    let visit = visits[slot] ?? (slot - offsets[source] + 1)
                    if visit <= first { return visit == first }
                }
                let target = topology.targets[slot] - 1
                if sampledEnabledness != nil {
                    switch sampledMoves[slot][scope] {
                    case .observed(let taking): return taking
                    case .matched:
                        return try Machine.projectedFairMove(fairness[scope], from: snapshots[source], to: snapshots[target])
                    case .pending: break
                    }
                }
                return try Machine.takesFairMove(fairness[scope], action: actions[slot],
                                                 from: snapshots[source], to: snapshots[target])
            },
            actionOrder: { names[$0]! < names[$1]! }, enabledness: enabled)
    }
}
