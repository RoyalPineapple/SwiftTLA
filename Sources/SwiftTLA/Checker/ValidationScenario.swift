import Foundation

public struct PropertyReference: Hashable, Sendable {
    private let identity = UUID()
    package let name: String
    package let displayLabel: String?

    package init(name: String, displayLabel: String? = nil) {
        self.name = name
        self.displayLabel = displayLabel
    }
}

public protocol ModelProperty: ValidationCheck {
    var reference: PropertyReference { get }
}

extension ModelProperty {
    public var validationCheckReference: ValidationCheckReference { .property(reference) }
}

public enum ValidationExpectation: String, Sendable, Codable {
    case satisfied
    case violated
}

/// A violation expectation selects its property and overrides default satisfaction.
@_documentation(visibility: internal)
public func _nativeValidationExpectations<Property: Hashable>(
    checking: Set<Property>, expectingViolations: Set<Property>
) -> [Property: ValidationExpectation] {
    var result = Dictionary(uniqueKeysWithValues: checking.map { ($0, ValidationExpectation.satisfied) })
    for property in expectingViolations { result[property] = .violated }
    return result
}

public enum ValidationCheckingMode: Equatable, Sendable, Codable {
    case exhaustive
    case decisiveCounterexample
    case simulation(traces: Int, maximumDepth: Int)

    public var rawValue: String {
        switch self {
        case .exhaustive: "exhaustive"
        case .decisiveCounterexample: "decisiveCounterexample"
        case .simulation(let traces, let maximumDepth): "simulation:\(traces):\(maximumDepth)"
        }
    }
}

public struct FairnessProfileReference: Hashable, Sendable {
    private let identity = UUID()
}

package struct FairnessProfileDecl: SpecComponent, Sendable {
    package let name: String
    package let reference: FairnessProfileReference
    package let excludedLabels: [AlgorithmLabelModel]

    package init(name: String, excludedLabels: [AlgorithmLabelModel]) {
        self.name = name
        reference = .init()
        self.excludedLabels = excludedLabels
    }
}

public struct ModelChecks<Property: Hashable & Sendable>: Equatable, Sendable {
    public let properties: Set<Property>
    public let checkDeadlock: Bool
    /// The caller keeps a `ReachabilityGraph` from the run's events. The search then reports every
    /// state that matches a goal, ends at the first evaluation failure, returns a fairness failure
    /// with its summary instead of throwing it, and leaves temporal and refinement properties to the
    /// graph. Generated scenarios pass the value through unchanged, so a VIEW keeps working.
    package private(set) var retainsGraph = false
    package private(set) var capturesInvocationScope = false
    /// Also used by graph consumers that stream through all evaluation failures.
    package var capturesIdentityEvidence = false
    package private(set) var retainsOrderedActionFailureHistory = true
    package var boundaryTemporalProperties: Set<Property> = []

    public let globalFreeze: GlobalFreeze?
    /// A requested comparison for generated full-snapshot traversal. Nil uses the existing machine default.
    public private(set) var stateComparison: NativeStateComparison?

    public init(properties: Set<Property>, checkDeadlock: Bool = true, globalFreeze: GlobalFreeze? = nil,
                stateComparison: NativeStateComparison? = nil) {
        self.globalFreeze = globalFreeze
        self.stateComparison = stateComparison
        self.properties = properties
        self.checkDeadlock = checkDeadlock
    }

    fileprivate func comparingStates(using comparison: NativeStateComparison?) -> Self {
        var checks = self
        checks.stateComparison = comparison ?? stateComparison
        return checks
    }

    package var retainingGraph: Self {
        var checks = self
        checks.retainsGraph = true
        return checks
    }

    package var retainingInvocationScope: Self {
        var checks = self
        checks.capturesInvocationScope = true
        return checks
    }

    /// The caller consumes traversal outcomes without retaining the reached write diagnostics.
    package var omittingOrderedActionFailureHistory: Self {
        var checks = self
        checks.retainsOrderedActionFailureHistory = false
        return checks
    }
}

/// Compiler contract for generated scenarios whose complete starts are represented
/// by their formal projections. Handwritten scenarios run fresh by default.
public protocol _GeneratedBuildCheckScenario: ModelValidationScenario {}

public protocol ModelValidationScenario: Sendable {
    associatedtype Machine: StateMachine
    associatedtype Property: Hashable, Sendable where Property == Machine.Property
    var name: String { get }
    var displayName: String { get }
    var checking: ModelChecks<Property> { get }
    var checkingMode: ValidationCheckingMode { get }
    var behavior: ModelBehavior { get }
    var expectations: [Property: ValidationExpectation] { get }
    var deadlockExpectation: ValidationExpectation? { get }
    var postconditionName: String? { get }
    var postconditionExpectation: ValidationExpectation? { get }
    func initialMachines() throws -> [Machine]
    func initialOutcomes() throws -> InitialEvaluationOutcomes<Machine>
    func fairnessConditions(on machine: Machine) throws -> [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]
    var formalPropertyNames: [Property: String] { get }
    var usesView: Bool { get }
    var selectedViewOperator: String? { get }
    var selectedViewName: String? { get }
    var usesSampledInitialStates: Bool { get }
    /// Whether `initialMachines()` enumerates every legal start for this scenario's configuration.
    var enumeratesAllInitialStates: Bool { get }
    var selectedSymmetry: String? { get }
    var selectedFairnessProfileName: String? { get }
    static var modelDeclarationName: String { get }
    var compilationIdentity: String { get }
    func externalRunParameters() throws -> TLAStateProjection?
    func formalInteractions() throws -> [FormalPublicActionContract]
    func checkPublicActions() throws -> [PublicActionResult]
    /// Custom implementations that delegate to native traversal must forward the supplied
    /// checks and fairness scopes so a report can retain its actual invocation evidence.
    func runValidation(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property>
    func runValidation(initialOutcomes: InitialEvaluationOutcomes<Machine>, maximumStates: Int,
        checking: ModelChecks<Property>, stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property>
    func captureValidation(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        observe: (MachineValidationObservation<Machine>) throws -> Void) throws -> MachineValidationSummary<Property>
    func formalIdentityProjection(of snapshot: Machine.Snapshot, using machine: Machine,
        atLevel level: Int) throws -> TLAStateProjection
    func postconditionSatisfied(after summary: MachineValidationSummary<Property>) throws -> Bool?
}

/// One call to TLC PrintT or Print, in evaluation order.
public enum AssumptionPrint<Value: Sendable>: Sendable {
    case value(Value)
    case returning(Value, Value)
}

extension AssumptionPrint: Equatable where Value: Equatable {}

/// The product result for a configured module with no state machine.
public struct AssumptionEvaluation: Sendable {
    public let satisfied: Bool
    public let prints: [AssumptionPrint<TLAValue>]

    public var evaluatedValues: [TLAValue] {
        prints.flatMap { event in
            switch event {
            case .value(let value): [value]
            case .returning(let value, let result): [value, result]
            }
        }
    }

    public init(satisfied: Bool, evaluatedValues: [TLAValue]) {
        self.satisfied = satisfied
        self.prints = evaluatedValues.map(AssumptionPrint.value)
    }

    public init(satisfied: Bool, prints: [AssumptionPrint<TLAValue>]) {
        self.satisfied = satisfied
        self.prints = prints
    }
}

/// A configured module that evaluates assumptions but declares no state machine.
public protocol AssumptionValidationScenario: Sendable {
    var modelDeclarationName: String { get }
    var compilationIdentity: String { get }
    func formalParameters() throws -> TLAStateProjection
    var name: String { get }
    var displayName: String { get }
    func evaluateAssumptions() throws -> AssumptionEvaluation
}

extension ModelValidationScenario {
    public static var modelDeclarationName: String { String(describing: Machine.self) }
    public func externalRunParameters() throws -> TLAStateProjection? { nil }

    public func initialOutcomes() throws -> InitialEvaluationOutcomes<Machine> {
        try .init(states: initialMachines(), failures: [])
    }

    public var checkingMode: ValidationCheckingMode { .exhaustive }
    public var usesView: Bool { false }
    public var selectedViewOperator: String? { nil }
    public var selectedViewName: String? { nil }
    public var usesSampledInitialStates: Bool { false }
    public var enumeratesAllInitialStates: Bool { false }
    public var selectedSymmetry: String? { nil }
    public var selectedFairnessProfileName: String? { nil }
    public func formalInteractions() throws -> [FormalPublicActionContract] { [] }
    public func checkPublicActions() throws -> [PublicActionResult] { [] }
    public var postconditionName: String? { nil }
    public var postconditionExpectation: ValidationExpectation? { nil }

    public func postconditionSatisfied(after summary: MachineValidationSummary<Property>) throws -> Bool? { nil }

    public func runValidation(maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        try runValidation(initialOutcomes: initialOutcomes(), maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
    }

    public func runValidation(initialOutcomes: InitialEvaluationOutcomes<Machine>, maximumStates: Int,
        checking: ModelChecks<Property>, stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        if initialOutcomes.firstFailure == nil {
            return try runValidation(initialMachines: initialOutcomes.states, maximumStates: maximumStates,
                checking: checking, stopOnViolation: stopOnViolation,
                stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
        }
        guard !usesView else { throw ExplorationError.viewRequiresStreamingValidation }
        return try MachineValidator.run(initialOutcomes: initialOutcomes, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
    }

    public func runValidation(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        try MachineValidator.run(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
    }

    /// Custom scenarios may implement only the event stream. Keep their traversal and recover
    /// the discovery level at this boundary. Generated captures get the level from the checker.
    public func captureValidation(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        observe: (MachineValidationObservation<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        var levels: [Int] = []
        func level(after predecessor: Int?) throws -> Int {
            guard let predecessor else { return 1 }
            guard levels.indices.contains(predecessor) else { throw ExplorationError.configurationMismatch }
            let (level, overflow) = levels[predecessor].addingReportingOverflow(1)
            guard !overflow else { throw ExplorationError.levelOverflow }
            return level
        }
        return try runValidation(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
            stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness) { event in
            let observedLevel: Int?
            switch event {
            case .state(let id, _, let initial, let predecessor, _):
                guard id == levels.count, initial == (predecessor == nil) else { throw ExplorationError.configurationMismatch }
                let discovered = try level(after: predecessor)
                levels.append(discovered)
                observedLevel = discovered
            case .invariantFailure(_, _, let predecessor, _), .reachability(_, _, let predecessor, _):
                observedLevel = try level(after: predecessor)
            default: observedLevel = nil
            }
            try observe(.init(event: event, checkingLevel: observedLevel, identity: nil))
        }
    }

    public func formalIdentityProjection(of snapshot: Machine.Snapshot, using machine: Machine,
        atLevel level: Int) throws -> TLAStateProjection {
        return try machine.formalProjection(of: snapshot)
    }

    public func fairnessConditions(on machine: Machine) throws -> [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] {
        try machine.fairnessConditions()
    }

    private func nativeCheckInputs() throws -> ([Machine], [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?) {
        let initial = try initialMachines()
        let fairness = behavior == .specification ? try initial.first.map { try fairnessConditions(on: $0) } : nil
        return (initial, fairness)
    }

    /// The scenario's own run of the search, so a selected VIEW decides state identity.
    package func search(_ initial: [Machine], maximumStates: Int) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, emit in
            try runValidation(initialMachines: initial, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
        }
    }

    public func check(maximumStates: Int) throws -> NativeCheckResult<Machine> {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        let (initial, fairness) = try nativeCheckInputs()
        if let failure = try checkPublicActions().first(where: { $0.verdict != .passed }) {
            throw PublicActionCheckFailure(result: failure)
        }
        return try ReachabilityGraph.check(initialMachines: initial, maximumStates: maximumStates,
            checking: checking, behavior: behavior, fairness: fairness,
            search: search(initial, maximumStates: maximumStates))
    }

    public func checkReport(maximumStates: Int, stateComparison: NativeStateComparison? = nil) throws -> CheckReport<Machine> {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        let initial = try initialMachines()
        let postcondition = postconditionName.map {
            (name: $0, expected: postconditionExpectation ?? .satisfied, evaluate: postconditionSatisfied(after:))
        }
        let scenario = CheckReport<Machine>.Context.Scenario(displayName: displayName, configuredCheckingMode: checkingMode,
            formalSymmetry: selectedSymmetry, selectedFairnessProfile: selectedFairnessProfileName,
            startingSelection: startingSelection, enumeratesAllInitialStates: suppliesAllInitialStates,
            selectedViewName: selectedViewName)
        return try CheckReport(initial: initial, checking: checking.comparingStates(using: stateComparison), maximumStates: maximumStates,
                                     behavior: behavior, fairness: fairnessConditions(on:), scenario: scenario,
                                     requirements: .init(properties: expectations, deadlock: deadlockExpectation,
                                                         postcondition: postcondition, publicActions: checkPublicActions()),
                                     search: (identity: usesView ? .view : .fullSnapshot, viewOperator: selectedViewOperator,
                                              run: search(initial, maximumStates: maximumStates)))
    }

    public func explore(maximumStates: Int, stateComparison: NativeStateComparison? = nil) throws -> ReachabilityGraph<Machine> {
        let (initial, fairness) = try nativeCheckInputs()
        return try ReachabilityGraph(initialMachines: initial, maximumStates: maximumStates,
            checking: checking.comparingStates(using: stateComparison), behavior: behavior, fairness: fairness,
            search: search(initial, maximumStates: maximumStates))
    }

    public func simulate<Generator: RandomNumberGenerator>(
        maximumDepth: Int, traceCount: Int = 1, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        let initial = try initialMachines()
        let fairness = behavior == .specification ? try initial.first.map { try fairnessConditions(on: $0) } : nil
        return try MachineSimulator.runConfigured(initialMachines: initial, maximumDepth: maximumDepth,
            traceCount: traceCount, checking: checking, behavior: behavior, fairness: fairness, using: &generator)
    }

    public func simulate<Generator: RandomNumberGenerator>(
        using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        try simulate(initialMachines: initialMachines(), using: &generator)
    }

    /// Samples this scenario with its configured limits and returns the actual invocation settings.
    public func simulationReport<Generator: RandomNumberGenerator>(
        using generator: inout Generator
    ) throws -> NativeSimulationReport<Machine> {
        let limits = try configuredSimulationLimits()
        let initial = try initialMachines()
        let behavior = self.behavior
        let checking = self.checking
        let fairness = behavior == .specification ? try initial.first.map { try fairnessConditions(on: $0) } ?? [] : []
        var completion = (traces: 0, exclusions: NativeConstraintExclusions())
        let outcome = try MachineSimulator.runConfigured(initialMachines: initial, maximumDepth: limits.maximumDepth,
            traceCount: limits.traces, checking: checking, behavior: behavior, fairness: fairness,
            onCompletion: { completion = ($0, $1) }, using: &generator)
        return NativeSimulationReport(outcome: outcome, startingSnapshots: initial.map(\.snapshot), checking: checking,
            behavior: behavior, startingSelection: startingSelection, configuredViewName: selectedViewName,
            configuredViewOperator: selectedViewOperator, hasActionConstraint: Machine.hasActionConstraint,
            hasStateConstraint: Machine.hasStateConstraintForReport, exclusions: completion.exclusions,
            maximumTraces: limits.traces, maximumDepth: limits.maximumDepth,
            completedTraces: completion.traces,
            suppliedFairness: fairness.map(CheckReport<Machine>.FairnessScope.init))
    }

    package var startingSelection: NativeStartingSelection {
        usesSampledInitialStates ? .sampledCandidates : .configuredCandidates
    }

    /// Sampled candidates never cover every legal start, whatever the scenario declares.
    package var suppliesAllInitialStates: Bool { enumeratesAllInitialStates && !usesSampledInitialStates }

    package func simulate<Generator: RandomNumberGenerator>(
        initialMachines: [Machine], using generator: inout Generator,
        onTrace: ((NativeSimulationResult<Machine>) throws -> Void)? = nil,
        onCompletion: ((Int, NativeConstraintExclusions) -> Void)? = nil
    ) throws -> NativeSimulationResult<Machine> {
        let limits = try configuredSimulationLimits()
        let fairness = behavior == .specification
            ? try initialMachines.first.map { try fairnessConditions(on: $0) } : nil
        return try MachineSimulator.runConfigured(initialMachines: initialMachines,
            maximumDepth: limits.maximumDepth, traceCount: limits.traces, checking: checking,
            behavior: behavior, fairness: fairness, onTrace: onTrace, onCompletion: onCompletion, using: &generator)
    }

    private func configuredSimulationLimits() throws -> (traces: Int, maximumDepth: Int) {
        guard case .simulation(let traces, let maximumDepth) = checkingMode else {
            throw ExplorationError.simulationNotConfigured
        }
        return (traces, maximumDepth)
    }
}

package struct ValidationBinding: Sendable {
    package let parameter: ParameterReference
    package let value: StateExpr
    package init(parameter: ParameterReference, value: StateExpr) {
        self.parameter = parameter
        self.value = value
    }
}

package struct ValidationDeclaration: SpecComponent {
    package let name: String
    package let displayLabel: String?
    package let bindings: [ValidationBinding]
    package var expectations: [(property: PropertyReference, expected: ValidationExpectation)] = []
    package var deadlockExpectations: [ValidationExpectation] = []
    package var publicActionSelections: [PropertyReference] = []
    package var propertySelections: [[PropertyReference]] = []
    package var deadlockSelections: [Bool] = []
    package var behaviorSelections: [ModelBehavior] = []
    package var fairnessProfileSelections: [FairnessProfileReference] = []
    package var checkingModeSelections: [ValidationCheckingMode] = []
    package var symmetrySelections: [SymmetryReference] = []
    package var viewSelections: [StateExpr] = []
    package var postconditionSelections: [(name: String?, condition: StateExpr, expected: ValidationExpectation)] = []

    package init(name: String, displayLabel: String? = nil, bindings: [ValidationBinding]) {
        self.name = name
        self.displayLabel = displayLabel
        self.bindings = bindings
    }

    public func expect(_ property: some ModelProperty, _ expected: ValidationExpectation) -> Self {
        var copy = self
        copy.expectations.append((property.reference, expected))
        return copy
    }

    public func expectDeadlock(_ expected: ValidationExpectation) -> Self {
        var copy = self
        copy.deadlockExpectations.append(expected)
        return copy
    }

    public func checking(only properties: [any ValidationCheck]) -> Self {
        var copy = self
        var selected: [PropertyReference] = []
        for check in properties {
            switch check.validationCheckReference {
            case .property(let reference): selected.append(reference)
            case .publicAction(let reference): copy.publicActionSelections.append(reference)
            }
        }
        copy.propertySelections.append(selected)
        return copy
    }

    public func checkingDeadlock(_ enabled: Bool) -> Self {
        var copy = self
        copy.deadlockSelections.append(enabled)
        return copy
    }

    public func behavior(_ behavior: ModelBehavior) -> Self {
        var copy = self
        copy.behaviorSelections.append(behavior)
        return copy
    }

    public func usingFairness(_ profile: FairnessProfileDecl) -> Self {
        var copy = self
        copy.fairnessProfileSelections.append(profile.reference)
        return copy
    }

    public func checkingMode(_ mode: ValidationCheckingMode) -> Self {
        var copy = self
        copy.checkingModeSelections.append(mode)
        return copy
    }

    public func simulating(traces: Int, maximumDepth: Int = 100) -> Self {
        checkingMode(.simulation(traces: traces, maximumDepth: maximumDepth))
    }

    package func usingSymmetry(_ symmetry: SymmetrySetDecl) -> Self {
        var copy = self
        copy.symmetrySelections.append(symmetry.reference)
        return copy
    }

    /// Selects the typed value TLC uses to identify explored states for this scenario.
    public func viewing<Value: TLAValueType>(_ value: some TypedExpression<Value>) -> Self {
        var copy = self
        copy.viewSelections.append(value.stateExpr)
        return copy
    }

    /// Checks a model-checking result after the configured exploration completes.
    public func postcondition(_ condition: some TypedExpression<Bool>, name: String? = nil,
        expecting expected: ValidationExpectation = .satisfied) -> Self {
        var copy = self
        copy.postconditionSelections.append((name, condition.stateExpr, expected))
        return copy
    }
}
