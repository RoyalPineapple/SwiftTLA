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
    static var authoredBranchLocations: [Int: AuthoredBranchLocation] { get }
    var configurationForReport: String? { get }
    func describeEffects(arrivingAt snapshot: Snapshot) throws -> [String]
    func describeForReport(_ snapshot: Snapshot) throws -> String
    func formalCall(for action: Action) throws -> FormalActionCall
    static var formalPropertyNames: [Property: String] { get }
    static var propertyDisplayNames: [Property: String] { get }
    static var checksDeadlock: Bool { get }
    static var hasActionConstraint: Bool { get }
    func assumptionsHold() throws -> Bool
    func satisfiesStateConstraint() throws -> Bool
    func satisfiesActionConstraint(to successor: Self,
        checking context: inout CheckingContext<CheckingRegisters>) throws -> Bool
    /// A nil change predicate selects equality of the complete snapshot.
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>]
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>]
    /// `level` is the behavior length: 1 for an initial state, then one per transition.
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property]
    static var invariantProperties: [Property] { get }
    static var reachabilityProperties: [Property] { get }
    static var refinementProperties: [Property] { get }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property]
    func refinementFailures(in graph: inout ReachabilityGraph<Self>, checking: Set<Property>) throws -> [Property: RefinementFailure<Snapshot, Action>]
    func validationRefinementFailures(in graph: inout MachineValidationGraph<Self>, checking: Set<Property>) throws -> [Property: RefinementFailure<Snapshot, Action>]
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
}

extension StateMachine {
    public func describeEffects(arrivingAt snapshot: Snapshot) throws -> [String] { [] }
    public static var authoredBranchLocations: [Int: AuthoredBranchLocation] { [:] }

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

    var sourceName: String {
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

/// The public types chosen by an executable model declaration.
public protocol ModelDefinition: Sendable {
    associatedtype State: Hashable & GeneratedModelFields
    associatedtype Action: Hashable & Sendable
    associatedtype Configuration: GeneratedModelConfiguration = EmptyModelConfiguration
    associatedtype Effects: Sendable = Never
    associatedtype Machine: GeneratedModelMachine where Machine.State == State, Machine.Action == Action,
        Machine.Configuration == Configuration, Machine.Effects == Effects
}

/// A machine's `State` carries no conformance requirement here. An authored state gets its conformances from a
/// macro, and Swift does not always expand that macro when a machine's conformance is checked from inside a generic
/// call in another file. `ModelDefinition.State` keeps the requirement for generic code over a model.
public protocol GeneratedModelMachine: StateMachine {
    associatedtype State
    associatedtype Configuration: GeneratedModelConfiguration = EmptyModelConfiguration
    associatedtype Effects: Sendable = Never
    var state: State { get }
}

/// `State` carries no conformance requirement, for the reason given on `GeneratedModelMachine`.
public protocol ConfiguredGeneratedModel: StateMachine {
    associatedtype Configuration: GeneratedModelConfiguration
    associatedtype State
    associatedtype RefinementState: GeneratedModelFields = State
    var state: State { get }
    static func initialMachines(configuration: Configuration) throws -> [Self]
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

    /// Replays the recorded actions from this snapshot and configuration using application transitions.
    public func replay(_ witness: SafetyCounterexample<Self>) throws -> Self {
        guard let start = witness.trace.first, start.action == nil, start.state == snapshot,
              hasSameConfiguration(as: witness.configurationSource) else {
            throw ExplorationError.replayMismatch(step: 0)
        }
        var current = self
        for index in witness.trace.indices.dropFirst() {
            let step = witness.trace[index]
            guard let action = step.action,
                  let next = try current.successor(for: action, matching: step.state) else {
                throw ExplorationError.replayMismatch(step: index)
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
        var found = false
        for action in try actionCandidates() {
            var keepGoing = true
            var callbackFailed = false
            do {
                let actionFound = try visitSuccessors(for: action, checking: &context) { successor in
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
    case unsupportedRefinement(String)
    case undeclaredReachabilityProperty(String)
    case unsupportedValidationProperty(String)
    case viewRequiresStreamingValidation
    case unsupportedActionSampling
}

public enum ReachabilityOutcome<Snapshot: Hashable & Sendable>: Equatable, Sendable {
    case reached(Snapshot)
    case unreachable
}

public enum SafetyViolation<Property: Hashable & Sendable>: Hashable, Sendable {
    case invariant(Property)
    case deadlock
}

/// A decisive safety result. Other selected properties have no established verdict.
public struct SafetyCounterexample<Machine: StateMachine>: Sendable {
    public let violations: [SafetyViolation<Machine.Property>]
    public let trace: [(action: Machine.Action?, state: Machine.Snapshot)]
    public let checking: ModelChecks<Machine.Property>
    let configurationSource: Machine
    var branchIDs: [Int: Int] = [:]
    var locations: [Int: AuthoredBranchLocation] = [:]

    /// Zero is the starting snapshot. A transition can lack an unambiguous authored arm.
    public func branch(at step: Int) -> AuthoredBranchLocation? {
        branchIDs[step].flatMap { locations[$0] }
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

struct NativeReportLimit: Error {}

private struct NativeCheckStopped<Machine: StateMachine>: Error {
    let counterexample: SafetyCounterexample<Machine>
}

private struct NativeReachabilityFound<Machine: StateMachine>: Error {
    let trace: [(action: Machine.Action?, state: Machine.Snapshot)]
}

/// A complete reachable graph with native safety and temporal results for one finite configuration.
public struct ReachabilityGraph<Machine: StateMachine>: Sendable {
    private let machine: Machine
    private let predecessors: [Machine.Snapshot: (source: Machine.Snapshot, action: Machine.Action)]
    private let initialOrder: [Machine.Snapshot]
    public let safetyViolations: [Machine.Snapshot: [SafetyViolation<Machine.Property>]]
    /// States with no executable successor, before constraint filtering or check selection.
    public let deadlockedStates: Set<Machine.Snapshot>
    public let reachabilityResults: [Machine.Property: ReachabilityOutcome<Machine.Snapshot>]
    package let reachabilityTargets: [Machine.Property: Set<Machine.Snapshot>]
    public private(set) var refinementFailures: [Machine.Property: RefinementFailure<Machine.Snapshot, Machine.Action>] = [:]
    public private(set) var temporalResults: [Machine.Property: TemporalAnalysis<Machine.Snapshot, Machine.Action?>] = [:]
    private var checker: LivenessChecker<Machine.Snapshot, Machine.Action, Int>?
    let selectedFairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]
    private let fairnessEnabledness: [Int: [Machine.Snapshot: Bool]]
    let fairnessFailure: (any Error)?
    public let initialStates: Set<Machine.Snapshot>
    public let transitions: [Machine.Snapshot: [(action: Machine.Action, target: Machine.Snapshot)]]
    public let checking: ModelChecks<Machine.Property>
    public let behavior: ModelBehavior

    public init(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>? = nil,
        behavior: ModelBehavior = .specification) throws {
        try self.init(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, behavior: behavior, fairness: nil)
    }

    package init(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>?,
        behavior: ModelBehavior, fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?) throws {
        try self.init(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
            behavior: behavior, fairness: fairness, stopOnViolation: false)
    }

    /// Checks generated transitions in breadth-first order and stops at a safety violation.
    public static func check(initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Machine.Property>? = nil, behavior: ModelBehavior = .specification) throws -> NativeCheckResult<Machine> {
        try check(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, behavior: behavior, fairness: nil)
    }

    package static func check(initialMachines: [Machine], maximumStates: Int,
        checking: ModelChecks<Machine.Property>?, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?, reportingLimit: Bool = false) throws -> NativeCheckResult<Machine> {
        do {
            return .exhausted(try Self(initialMachines: initialMachines, maximumStates: maximumStates,
                                      checking: checking, behavior: behavior, fairness: fairness, stopOnViolation: true, reportingLimit: reportingLimit))
        } catch let stopped as NativeCheckStopped<Machine> {
            return .counterexample(stopped.counterexample)
        }
    }

    package static func reachabilityWitness(initialMachines: [Machine], property: Machine.Property,
        maximumStates: Int) throws -> [(action: Machine.Action?, state: Machine.Snapshot)]? {
        guard Machine.reachabilityProperties.contains(property) else {
            throw ExplorationError.undeclaredReachabilityProperty(String(reflecting: property))
        }
        do {
            _ = try Self(initialMachines: initialMachines, maximumStates: maximumStates,
                checking: .init(properties: [property], checkDeadlock: false), behavior: .initialAndNext,
                fairness: nil, stopOnViolation: false, stopOnReachability: property)
            return nil
        } catch let found as NativeReachabilityFound<Machine> {
            return found.trace
        }
    }

    private init(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>?,
        behavior: ModelBehavior, fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?,
        stopOnViolation: Bool, stopOnReachability: Machine.Property? = nil, reportingLimit: Bool = false) throws {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        guard let initialMachine = initialMachines.first else { throw ExplorationError.noInitialStates }
        var context = CheckingContext(registers: try initialMachine.initialCheckingRegisters())
        let checking = checking ?? ModelChecks(properties: Set(Machine.Property.allCases), checkDeadlock: Machine.checksDeadlock)
        self.checking = checking
        self.behavior = behavior
        let properties = try initialMachine.temporalProperties(checking: checking.properties)
        var scopes: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = []
        var fairnessFailure: (any Error)?
        // Later refinement queries still need the original raw enabledness.
        if behavior == .specification {
            do { scopes = try fairness ?? initialMachine.fairnessConditions() }
            catch { fairnessFailure = error }
        }
        selectedFairness = scopes
        var enabledness = Dictionary(uniqueKeysWithValues: scopes.indices.map {
            ($0, [Machine.Snapshot: Bool]())
        })
        machine = initialMachine
        var transitions: [Machine.Snapshot: [(action: Machine.Action, target: Machine.Snapshot)]] = [:]
        var pending: [Machine] = []
        var currentLayer: [Machine] = []
        var predecessors: [Machine.Snapshot: (source: Machine.Snapshot, action: Machine.Action)] = [:]
        var violations: [Machine.Snapshot: [SafetyViolation<Machine.Property>]] = [:]
        var deadlockedStates: Set<Machine.Snapshot> = []
        var reachabilityWitnesses: [Machine.Property: Machine.Snapshot] = [:]
        let reachabilityProperties = Set(Machine.reachabilityProperties).intersection(checking.properties)
        var reachabilityTargets = Dictionary(uniqueKeysWithValues: reachabilityProperties.map { ($0, Set<Machine.Snapshot>()) })
        let initialRoots = Set(initialMachines.map(\.snapshot))
        let retainPredecessors = stopOnViolation || stopOnReachability != nil
        let locations = stopOnViolation ? Machine.authoredBranchLocations : [:]
        let recordsBranches = !locations.isEmpty
        var incomingArms: [Machine.Snapshot: Int] = [:]
        var candidateArm: Int?
        func path(to snapshot: Machine.Snapshot,
                  from predecessor: (source: Machine.Snapshot, action: Machine.Action)? = nil)
            -> [(action: Machine.Action?, state: Machine.Snapshot)] {
            var path: [(action: Machine.Action?, state: Machine.Snapshot)] = []
            var current = snapshot
            if let predecessor {
                path.append((predecessor.action, current))
                current = predecessor.source
            }
            while let previous = predecessors[current] {
                path.append((previous.action, current))
                current = previous.source
            }
            path.append((nil, current))
            return path.reversed()
        }
        func stop(_ snapshot: Machine.Snapshot, failures: [SafetyViolation<Machine.Property>],
                  from predecessor: (source: Machine.Snapshot, action: Machine.Action)? = nil) throws {
            guard stopOnViolation, !failures.isEmpty else { return }
            let trace = path(to: snapshot, from: predecessor)
            var witness = SafetyCounterexample<Machine>(violations: failures, trace: trace, checking: checking,
                                                        configurationSource: initialMachine)
            if recordsBranches {
                witness.locations = locations
                for index in trace.indices.dropFirst() {
                    witness.branchIDs[index] = index == trace.count - 1 && predecessor != nil
                        ? candidateArm : incomingArms[trace[index].state]
                }
            }
            throw NativeCheckStopped(counterexample: witness)
        }
        func checkDiscoveredState(_ machine: Machine, atLevel level: Int,
                                  from predecessor: (source: Machine.Snapshot, action: Machine.Action)? = nil) throws {
            guard machine.hasSameConfiguration(as: initialMachine) else { throw ExplorationError.configurationMismatch }
            if let property = stopOnReachability,
               try machine.matchedReachabilityProperties(checking: [property]).contains(property) {
                throw NativeReachabilityFound<Machine>(trace: path(to: machine.snapshot, from: predecessor))
            }
            guard stopOnViolation else { return }
            try stop(machine.snapshot,
                     failures: machine.violatedInvariants(checking: checking.properties, atLevel: level).map(SafetyViolation.invariant),
                     from: predecessor)
        }
        func recordReachability(_ machine: Machine, from predecessor: (source: Machine.Snapshot, action: Machine.Action)? = nil) throws {
            for property in try machine.matchedReachabilityProperties(checking: checking.properties) {
                guard reachabilityProperties.contains(property) else {
                    throw ExplorationError.undeclaredReachabilityProperty(String(reflecting: property))
                }
                reachabilityTargets[property, default: []].insert(machine.snapshot)
                guard reachabilityWitnesses[property] == nil else { continue }
                reachabilityWitnesses[property] = machine.snapshot
                if !initialRoots.contains(machine.snapshot), predecessors[machine.snapshot] == nil {
                    predecessors[machine.snapshot] = predecessor
                }
            }
        }
        func recordBoundaryViolations(_ machine: Machine, atLevel level: Int, from predecessor: (source: Machine.Snapshot, action: Machine.Action)? = nil) throws {
            guard machine.hasSameConfiguration(as: initialMachine) else { throw ExplorationError.configurationMismatch }
            try recordReachability(machine, from: predecessor)
            guard !stopOnViolation else { return }
            let failures = try machine.violatedInvariants(checking: checking.properties, atLevel: level).map(SafetyViolation.invariant)
            guard !failures.isEmpty, violations[machine.snapshot] == nil else { return }
            violations[machine.snapshot] = failures
            if !initialRoots.contains(machine.snapshot), predecessors[machine.snapshot] == nil { predecessors[machine.snapshot] = predecessor }
        }
        func discover(_ machine: Machine, from predecessor: (source: Machine.Snapshot, action: Machine.Action)? = nil) throws -> Machine.Snapshot {
            guard machine.hasSameConfiguration(as: initialMachine) else { throw ExplorationError.configurationMismatch }
            let snapshot = machine.snapshot
            if let index = transitions.index(forKey: snapshot) {
                return transitions.keys[index]
            }
            guard transitions.count < maximumStates else {
                if reportingLimit { throw NativeReportLimit() }
                throw ExplorationError.stateLimitExceeded(maximumStates)
            }
            transitions[snapshot] = []
            if retainPredecessors { predecessors[snapshot] = predecessor }
            if recordsBranches, predecessor != nil { incomingArms[snapshot] = candidateArm }
            try recordReachability(machine)
            pending.append(machine)
            return snapshot
        }
        for machine in initialMachines {
            guard machine.hasSameConfiguration(as: initialMachine) else { throw ExplorationError.configurationMismatch }
            guard try machine.assumptionsHold() else { throw ExplorationError.assumptionViolated }
            try checkDiscoveredState(machine, atLevel: 1)
            guard try machine.satisfiesStateConstraint() else {
                try recordBoundaryViolations(machine, atLevel: 1)
                continue
            }
            _ = try discover(machine)
        }
        let initialStates = Set(transitions.keys)
        guard !initialStates.isEmpty else { throw ExplorationError.noInitialStates }
        self.initialStates = initialStates
        initialOrder = initialMachines.map(\.snapshot).filter(initialStates.contains)
        while !currentLayer.isEmpty || !pending.isEmpty {
            if currentLayer.isEmpty {
                try context.advanceLevel()
                swap(&currentLayer, &pending)
                currentLayer.reverse()
            }
            let machine = currentLayer.removeLast()
            try Task.checkCancellation()
            if recordsBranches { context.startRecordingBranchYields() }
            var successors = try machine.successors(checking: &context)
            let origins = recordsBranches ? context.finishRecordingBranchYields().filter(\.retained) : []
            candidateArm = nil
            var originIndex = 0
            var acceptedArms: [Int?] = []
            let hasOrigins = recordsBranches && !origins.isEmpty && origins.count == successors.count
            // In decisive mode discovery already checked this snapshot at its expansion level.
            var failures: [SafetyViolation<Machine.Property>] = []
            if !stopOnViolation {
                failures = try machine.violatedInvariants(checking: checking.properties, atLevel: context.level).map(SafetyViolation.invariant)
            }
            if successors.isEmpty {
                deadlockedStates.insert(machine.snapshot)
                if checking.checkDeadlock { failures.append(.deadlock) }
            }
            if !failures.isEmpty { violations[machine.snapshot] = failures }
            try stop(machine.snapshot, failures: failures)
            let (successorLevel, overflow) = context.level.addingReportingOverflow(1)
            guard !overflow else { throw ExplorationError.levelOverflow }
            // Fairness observes all enabled actions, including successors excluded by a constraint.
            let enabledSuccessors = fairnessFailure == nil && !scopes.isEmpty ? successors : []
            try successors.removeAll { successor in
                if hasOrigins { candidateArm = origins[originIndex].arm; originIndex += 1 }
                try checkDiscoveredState(successor.machine, atLevel: successorLevel, from: (machine.snapshot, successor.action))
                guard try machine.satisfiesActionConstraint(to: successor.machine, checking: &context) else {
                    try recordBoundaryViolations(successor.machine, atLevel: successorLevel,
                        from: (machine.snapshot, successor.action))
                    return true
                }
                guard try successor.machine.satisfiesStateConstraint() else {
                    try recordBoundaryViolations(successor.machine, atLevel: successorLevel, from: (machine.snapshot, successor.action))
                    return true
                }
                if hasOrigins { acceptedArms.append(candidateArm) }
                return false
            }
            originIndex = 0
            let edges = try successors.map { successor in
                if hasOrigins { candidateArm = acceptedArms[originIndex]; originIndex += 1 }
                return (action: successor.action,
                 target: try discover(successor.machine, from: (machine.snapshot, successor.action)))
            }
            transitions[machine.snapshot] = edges
            if fairnessFailure == nil {
                do {
                    for (scope, condition) in scopes.enumerated() {
                        enabledness[scope, default: [:]][machine.snapshot] = try enabledSuccessors.contains {
                            try condition.matches($0.action) && (condition.changes?(machine.snapshot,
                                $0.machine.snapshot) ?? (machine.snapshot != $0.machine.snapshot))
                        }
                    }
                } catch { fairnessFailure = error }
            }
        }
        self.transitions = transitions
        fairnessEnabledness = enabledness
        self.fairnessFailure = fairnessFailure
        self.predecessors = predecessors
        safetyViolations = violations
        self.deadlockedStates = deadlockedStates
        self.reachabilityTargets = reachabilityTargets
        reachabilityResults = Dictionary(uniqueKeysWithValues: reachabilityProperties.map { property in
            (property, reachabilityWitnesses[property].map(ReachabilityOutcome.reached) ?? .unreachable)
        })
        if !properties.isEmpty {
            let checker = try temporalChecker()
            let fairness = selectedFairness
            temporalResults = try properties.mapValues {
                try checker.analyze($0, initialStates: Array(initialStates), renderScope: { fairness[$0].name })
            }
        }
        refinementFailures = try initialMachine.refinementFailures(in: &self, checking: checking.properties)
        checker = nil
    }

    /// A shortest native execution trace, including its initial state.
    public func trace(to target: Machine.Snapshot) throws -> [(action: Machine.Action?, state: Machine.Snapshot)] {
        guard transitions.index(forKey: target) != nil || safetyViolations.index(forKey: target) != nil || reachabilityResults.values.contains(.reached(target)) else { throw ExplorationError.traceTargetNotReachable }
        let inGraph = transitions.index(forKey: target) != nil
        let root = inGraph ? target : predecessors[target]?.source
        guard let root else { return [(nil, target)] }
        var queue = initialOrder
        var visited = Set(queue)
        var paths: [Machine.Snapshot: (source: Machine.Snapshot, action: Machine.Action)] = [:]
        var index = 0
        while !visited.contains(root), index < queue.count {
            let source = queue[index]
            index += 1
            for edge in transitions[source] ?? [] where visited.insert(edge.target).inserted {
                paths[edge.target] = (source, edge.action)
                if edge.target == root { break }
                queue.append(edge.target)
            }
        }
        guard visited.contains(root) else { throw ExplorationError.traceTargetNotReachable }
        var path: [(action: Machine.Action?, state: Machine.Snapshot)] = []
        var current = root
        while let previous = paths[current] {
            path.append((previous.action, current))
            current = previous.source
        }
        path.append((nil, current))
        path.reverse()
        if !inGraph, let boundary = predecessors[target] {
            path.append((boundary.action, target))
        }
        return path
    }
}

extension ReachabilityGraph {
    package func formalProjection(of snapshot: Machine.Snapshot) throws -> TLAStateProjection {
        guard transitions.index(forKey: snapshot) != nil || safetyViolations.index(forKey: snapshot) != nil || reachabilityResults.values.contains(.reached(snapshot)) else { throw ExplorationError.traceTargetNotReachable }
        return try machine.formalProjection(of: snapshot)
    }

    package func formalCall(for action: Machine.Action) throws -> FormalActionCall {
        try machine.formalCall(for: action)
    }

    mutating func temporalChecker() throws -> LivenessChecker<Machine.Snapshot, Machine.Action, Int> {
        if let fairnessFailure { throw fairnessFailure }
        if let checker { return checker }
        let snapshots = Array(transitions.keys)
        let stateOrder = Dictionary(uniqueKeysWithValues: snapshots.enumerated().map { ($0.element, $0.offset) })
        let actionNames = Dictionary(uniqueKeysWithValues: Set(transitions.values.flatMap { $0.map(\.action) }).map {
            ($0, String(describing: $0))
        })
        let fairness = selectedFairness
        let progress: [[Machine.Snapshot: Set<Machine.Snapshot>]?] = try fairness.map { condition in
            guard let changes = condition.changes else { return nil }
            return try Dictionary(uniqueKeysWithValues: transitions.map { source, successors in
                (source, Set(try successors.filter {
                    try condition.matches($0.action) && changes(source, $0.target)
                }.map(\.target)))
            })
        }
        let checker = LivenessChecker<Machine.Snapshot, Machine.Action, Int>(
            states: Set(snapshots),
            transitions: Dictionary(uniqueKeysWithValues: transitions.map { source, successors in
                (source, successors.map { successor in
                    GraphEdge(source: source, action: successor.action, target: successor.target)
                })
            }),
            fairness: fairness.indices.map { ($0, fairness[$0].isStrong) },
            matches: { action, scope in fairness[scope].matches(action) },
            changes: { source, target, scope in
                guard let projected = progress[scope] else { return source != target }
                return projected[source]?.contains(target) == true
            },
            actionOrder: { actionNames[$0]! < actionNames[$1]! },
            stateOrder: { stateOrder[$0]! < stateOrder[$1]! },
            enabledness: fairnessEnabledness
        )
        self.checker = checker
        return checker
    }
}
