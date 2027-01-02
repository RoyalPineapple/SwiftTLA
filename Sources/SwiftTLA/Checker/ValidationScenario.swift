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

public protocol ModelProperty: Sendable {
    var reference: PropertyReference { get }
}

public enum ValidationExpectation: String, Sendable, Codable {
    case satisfied
    case violated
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

public struct ModelChecks<Property: Hashable & Sendable>: Equatable, Sendable {
    public let properties: Set<Property>
    public let checkDeadlock: Bool
    /// The caller keeps a `ReachabilityGraph` from the run's events. The search then reports every
    /// state that matches a goal, ends at the first evaluation failure, returns a fairness failure
    /// with its summary instead of throwing it, and leaves temporal and refinement properties to the
    /// graph. Generated scenarios pass the value through unchanged, so a VIEW keeps working.
    package private(set) var retainsGraph = false
    package private(set) var capturesInvocationScope = false
    /// Include identity coverage for retained graphs and reachability on a VIEW.
    package var capturesIdentityEvidence = false
    package var collectRuns = false

    public let globalFreeze: GlobalFreeze?
    /// A requested comparison for a generated identity (full snapshot or VIEW). Nil uses the default: fingerprints
    /// on a 64-bit platform. Identities a caller defines are always compared exactly.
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

}

package protocol ModelValidationScenario: Sendable {
    associatedtype Machine: StateMachine
    associatedtype Property: Hashable, Sendable where Property == Machine.Property
    var name: String { get }
    var displayName: String { get }
    var checking: ModelChecks<Property> { get }
    var checkingMode: ValidationCheckingMode { get }
    var behavior: ModelBehavior { get }
    var expectations: [Property: ValidationExpectation] { get }
    var deadlockExpectation: ValidationExpectation? { get }
    func initialMachines() throws -> [Machine]
    func fairnessConditions(on machine: Machine) throws -> [MachineFairnessCondition<Machine.Identity, Machine.Action>]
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
    /// The same conversation supplies streaming events and, when requested, the retained rows.
    func runValidation(
        initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Property>, stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>], fairnessFailure: (any Error)?,
        recording: (retainGraph: Bool, projectIdentity: Bool),
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> (summary: MachineValidationSummary<Property>, graph: CheckedGraph<Machine>?)
    func formalIdentityProjection(of snapshot: Machine.Identity, using machine: Machine,
        atLevel level: Int) throws -> TLAStateProjection
}

/// One call to TLC PrintT or Print, in evaluation order.
public enum AssumptionPrint<Value: Sendable>: Sendable {
    case value(Value)
    case returning(Value, Value)
}

extension AssumptionPrint: Equatable where Value: Equatable {}

/// The comparison fixtures for assumption-only modules observe the same values that
/// TLC records. While the author's assumptions run for a check, each call is collected in
/// the AssumptionEvaluation; anywhere else it prints, as TLC's PrintT and Print do.
@_spi(AssumptionComparison)
public enum TLCComparison {
    public static func record<Value: TLAValueType>(_ value: Value) -> Bool {
        if let prints = AssumptionPrints.current {
            prints.append(.value(value.tlaValue))
        } else {
            Swift.print(value.tlaValue)
        }
        return true
    }

    public static func record<Value: TLAValueType, Result: TLAValueType>(_ value: Value, returning result: Result) -> Result {
        if let prints = AssumptionPrints.current {
            prints.append(.returning(value.tlaValue, result.tlaValue))
        } else {
            Swift.print(value.tlaValue, result.tlaValue)
        }
        return result
    }
}

/// The prints of the assumptions that are running now, in the order the author's code makes them.
package final class AssumptionPrints: Sendable {
    @TaskLocal static var current: AssumptionPrints?
    /// Told the Swift name of each assumption before it runs: `#check` writes it where a crash report can read it.
    @TaskLocal package static var willEvaluate: (@Sendable (String) -> Void)?

    private let events = Locked<[AssumptionPrint<TLAValue>]>([])

    func append(_ event: AssumptionPrint<TLAValue>) { events.withLock { $0.append(event) } }

    var all: [AssumptionPrint<TLAValue>] { events.withLock { $0 } }
}

/// Runs the author's `@Assumption` getters in declaration order, as TLC takes the module's ASSUMEs, until one is false,
/// and collects what they print. A Swift trap in a getter stops the process, as it does in the app: `#check` runs this
/// in a child process and reports the trap as a crash in that assumption.
@_documentation(visibility: internal)
public func _authoredAssumptions(_ assumptions: [(name: String, holds: () -> Bool)]) -> AssumptionEvaluation {
    let prints = AssumptionPrints()
    var evaluated = 0
    var satisfied = true
    AssumptionPrints.$current.withValue(prints) {
        for assumption in assumptions {
            AssumptionPrints.willEvaluate?(assumption.name)
            evaluated += 1
            guard assumption.holds() else { satisfied = false; return }
        }
    }
    var evaluation = AssumptionEvaluation(satisfied: satisfied, prints: prints.all)
    evaluation.assumptionsEvaluated = evaluated
    return evaluation
}

/// A setting of an assumption-only model, as the author's struct stores it: the same value when the generated
/// configuration stores the author's type, else the author's type rebuilt from the formal one.
@_documentation(visibility: internal)
public func _assumedSetting<Value>(_ value: Value) -> Value { value }

@_documentation(visibility: internal)
public func _assumedSetting<Source: TLAValueType, Target: TLAValueType>(_ value: Source) throws -> Target {
    try _nativeCheckedProjection(value)
}

/// A model with configuration and `@Assumption` claims but no state or steps. `#check` evaluates its assumptions with
/// the author's own getters. The macro declares the conformance.
public protocol AssumptionModel {
    associatedtype Configuration: Sendable = EmptyModelConfiguration
    @_documentation(visibility: internal)
    static var _boundReduction: _ModelReduction<Self>? { get }
    /// The Swift names of the model's `@Assumption` properties, in declaration order.
    @_documentation(visibility: internal)
    static var _assumptionNames: [String] { get }
}

extension AssumptionModel {
    package static var _comparisonInput: (path: String, digest: String)? { _boundReduction?.comparison }
}

/// The product result for a configured module with no state machine.
/// Hears every event of the search a report runs. `began` says whether that search keeps each state as the model's own
/// rather than as one of a family (a swap, a VIEW or a linked projection); `finished`, whether it ran to the end. A
/// search that stops at its limit never finishes.
package struct SearchWatch<Machine: StateMachine> {
    package let began: (_ concrete: Bool) -> Void
    package let observe: (MachineValidationObservation<Machine>) throws -> Void
    package let finished: (_ exhausted: Bool) -> Void

    package init(began: @escaping (_ concrete: Bool) -> Void,
                 observe: @escaping (MachineValidationObservation<Machine>) throws -> Void,
                 finished: @escaping (_ exhausted: Bool) -> Void) {
        self.began = began
        self.observe = observe
        self.finished = finished
    }
}

public struct AssumptionEvaluation: Sendable {
    public let satisfied: Bool
    public let prints: [AssumptionPrint<TLAValue>]
    /// How many of the model's assumptions ran, in declaration order: all of them, or up to the first that is false.
    package var assumptionsEvaluated = 0

    public var evaluatedValues: [TLAValue] {
        prints.flatMap { event in
            switch event {
            case .value(let value): [value]
            case .returning(let value, let result): [value, result]
            }
        }
    }

    public init(satisfied: Bool, prints: [AssumptionPrint<TLAValue>]) {
        self.satisfied = satisfied
        self.prints = prints
    }
}

/// A configured module that evaluates assumptions but declares no state machine.
package protocol AssumptionValidationScenario: Sendable {
    var modelDeclarationName: String { get }
    var compilationIdentity: String { get }
    func formalParameters() throws -> TLAStateProjection
    var name: String { get }
    var displayName: String { get }
    func evaluateAssumptions() throws -> AssumptionEvaluation
}

extension ModelValidationScenario {
    package static var modelDeclarationName: String { String(describing: Machine.self) }
    package func externalRunParameters() throws -> TLAStateProjection? { nil }

    package var checkingMode: ValidationCheckingMode { .exhaustive }
    package var usesView: Bool { false }
    package var selectedViewOperator: String? { nil }
    package var selectedViewName: String? { nil }
    package var usesSampledInitialStates: Bool { false }
    package var enumeratesAllInitialStates: Bool { false }
    package var selectedSymmetry: String? { nil }
    package var selectedFairnessProfileName: String? { nil }
    package func formalInteractions() throws -> [FormalPublicActionContract] { [] }
    package func checkPublicActions() throws -> [PublicActionResult] { [] }
    package func runValidation(maximumStates: Int, checking: ModelChecks<Property>,
                               stopOnViolation: Bool, stopOnReachability: Bool,
                               fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>] = [],
                               emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        try runValidation(initialMachines: initialMachines(), maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
    }

    package func runValidation(
        initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Property>, stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        try runValidation(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, fairnessFailure: nil, recording: (retainGraph: false, projectIdentity: false)) {
            try emit($0.event)
        }.summary
    }

    package func captureValidation(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
                                   stopOnViolation: Bool, stopOnReachability: Bool,
                                   fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>],
                                   observe: (MachineValidationObservation<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        try runValidation(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, retaining: false, observe: observe).summary
    }

    package func runValidation(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>],
        fairnessFailure: (any Error)? = nil, retaining: Bool, projectIdentity: Bool = true,
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> (summary: MachineValidationSummary<Property>, graph: CheckedGraph<Machine>?) {
        try runValidation(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, fairnessFailure: fairnessFailure,
            recording: (retainGraph: retaining, projectIdentity: projectIdentity), observe: observe)
    }

    package func runValidation(
        initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Property>, stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>], fairnessFailure: (any Error)?,
        recording: (retainGraph: Bool, projectIdentity: Bool),
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> (summary: MachineValidationSummary<Property>, graph: CheckedGraph<Machine>?) {
        // The default traversal uses concrete snapshots. A bound VIEW supplies its own identity in CheckRequest.
        try CheckerRun.validate(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, fairnessFailure: fairnessFailure, retaining: recording.retainGraph, observe: observe)
    }

    package func formalIdentityProjection(of snapshot: Machine.Identity, using machine: Machine,
        atLevel level: Int) throws -> TLAStateProjection {
        try machine.formalProjection(of: snapshot)
    }

    package func fairnessConditions(on machine: Machine) throws -> [MachineFairnessCondition<Machine.Identity, Machine.Action>] {
        try machine.fairnessConditions()
    }

    private func nativeCheckInputs() throws -> ([Machine], [MachineFairnessCondition<Machine.Identity, Machine.Action>]?) {
        let initial = try initialMachines()
        let fairness = behavior == .specification ? try initial.first.map { try fairnessConditions(on: $0) } : nil
        return (initial, fairness)
    }

    /// The scenario's own run of the search, so a selected VIEW decides state identity.
    package func search(_ initial: [Machine], maximumStates: Int) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, retaining, observe in
            try runValidation(initialMachines: initial, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness,
                retaining: retaining, projectIdentity: false, observe: observe)
        }
    }

    package func check(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
        behavior: ModelBehavior, fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]?
    ) throws -> NativeCheckResult<Machine> {
        try ReachabilityGraph.check(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, behavior: behavior, fairness: fairness,
            search: search(initialMachines, maximumStates: maximumStates))
    }

    package func check(maximumStates: Int) throws -> NativeCheckResult<Machine> {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        let (initial, fairness) = try nativeCheckInputs()
        if let failure = try checkPublicActions().first(where: { $0.verdict != .passed }) {
            throw PublicActionCheckFailure(result: failure)
        }
        return try check(initialMachines: initial, maximumStates: maximumStates, checking: checking,
            behavior: behavior, fairness: fairness)
    }

    package func checkReport(maximumStates: Int, stateComparison: NativeStateComparison? = nil) throws -> CheckReport<Machine> {
        try checkReport(initial: initialMachines(), maximumStates: maximumStates, stateComparison: stateComparison)
    }

    /// The reporting client can consume a quotient. Full graph and exact comparison clients always use concrete keys.
    package func checkReport(initial: [Machine], maximumStates: Int, stateComparison: NativeStateComparison? = nil,
                             plan: LinkedSearch? = nil, capture: LinkedCapture<Machine>? = nil,
                             swapping group: ValueSymmetryGroup? = nil,
                             discovery: ((LinkedSearch.Discovery) -> Void)? = nil,
                             watch: SearchWatch<Machine>? = nil) throws -> CheckReport<Machine> {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        var run: ReachabilityGraph<Machine>.Search
        let multipleMatches = group?.checksChoices == true ? Locked(false) : nil
        if let group {
            // Only claims every swap leaves unchanged come here: a claim over whole behaviors needs every state.
            guard !usesView, stateComparison == nil, plan == nil, capture == nil,
                  checking.properties.isSubset(of: Set(Machine.invariantProperties + Machine.reachabilityProperties))
            else { throw ExplorationError.unsupportedSymmetryScope }
            run = CheckerRun.symmetricSearch(group, multipleMatches: multipleMatches, initial: initial, maximumStates: maximumStates)
        } else if let capture, !usesView, stateComparison == nil, plan?.needsProjection != true {
            run = CheckerRun.recordingSearch(capture, initial: initial, maximumStates: maximumStates)
        } else if let plan, plan.needsProjection, !usesView, stateComparison == nil {
            run = CheckerRun.linkedSearch(plan, initial: initial, maximumStates: maximumStates,
                                          capture: capture, discovery: discovery)
        } else {
            run = search(initial, maximumStates: maximumStates)
        }
        if let watch {
            // A swap, a VIEW or a linked projection keeps one state for several of the model's own.
            let concrete = group == nil && !usesView && plan?.needsProjection != true
            let search = run
            run = { checking, stopOnViolation, stopOnReachability, fairness, retaining, observe in
                watch.began(concrete)
                let result = try search(checking, stopOnViolation, stopOnReachability, fairness, retaining) { event in
                    try watch.observe(event)
                    try observe(event)
                }
                watch.finished(result.summary.completion == .exhausted)
                return result
            }
        }
        let scenario = CheckReport<Machine>.Context.Scenario(displayName: displayName, configuredCheckingMode: checkingMode,
            formalSymmetry: selectedSymmetry, selectedFairnessProfile: selectedFairnessProfileName,
            startingSelection: startingSelection, enumeratesAllInitialStates: enumeratesAllInitialStates && !usesSampledInitialStates,
            selectedViewName: selectedViewName)
        let report = try CheckReport(initial: initial, checking: checking.comparingStates(using: stateComparison),
                                     maximumStates: maximumStates,
                                     behavior: behavior, fairness: fairnessConditions(on:), scenario: scenario,
                                     requirements: .init(properties: expectations, deadlock: deadlockExpectation,
                                                         publicActions: checkPublicActions()),
                                     search: (identity: group != nil ? .symmetry : usesView ? .view : .fullSnapshot,
                                              viewOperator: selectedViewOperator,
                                              run: run))
        if multipleMatches?.withLock({ $0 }) == true { throw OrderDependentChoice() }
        return report
    }

    package func explore(maximumStates: Int, stateComparison: NativeStateComparison? = nil) throws -> ReachabilityGraph<Machine> {
        let (initial, fairness) = try nativeCheckInputs()
        return try ReachabilityGraph(initialMachines: initial, maximumStates: maximumStates,
            checking: checking.comparingStates(using: stateComparison), behavior: behavior, fairness: fairness,
            search: search(initial, maximumStates: maximumStates))
    }

    package func simulate<Generator: RandomNumberGenerator>(
        maximumDepth: Int, traceCount: Int = 1, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        let initial = try initialMachines()
        let fairness = behavior == .specification ? try initial.first.map { try fairnessConditions(on: $0) } : nil
        return try Sampling.run(initialMachines: initial, maximumDepth: maximumDepth,
            traceCount: traceCount, checking: checking, behavior: behavior, fairness: fairness, using: &generator)
    }

    package func simulate<Generator: RandomNumberGenerator>(
        using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        try simulate(initialMachines: initialMachines(), using: &generator)
    }

    private var startingSelection: NativeStartingSelection {
        usesSampledInitialStates ? .sampledCandidates : .configuredCandidates
    }

    package func simulate<Generator: RandomNumberGenerator>(
        initialMachines: [Machine], using generator: inout Generator,
        onTrace: ((NativeSimulationResult<Machine>) throws -> Void)? = nil
    ) throws -> NativeSimulationResult<Machine> {
        let limits = try configuredSimulationLimits()
        let fairness = behavior == .specification
            ? try initialMachines.first.map { try fairnessConditions(on: $0) } : nil
        return try Sampling.run(initialMachines: initialMachines,
            maximumDepth: limits.maximumDepth, traceCount: limits.traces, checking: checking,
            behavior: behavior, fairness: fairness, onTrace: onTrace, using: &generator)
    }

    private func configuredSimulationLimits() throws -> (traces: Int, maximumDepth: Int) {
        guard case .simulation(let traces, let maximumDepth) = checkingMode else {
            throw ExplorationError.simulationNotConfigured
        }
        return (traces, maximumDepth)
    }
}
