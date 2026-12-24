/// Why a sampled behavior stopped without establishing any selected check.
public enum SimulationStopReason: Equatable, Sendable {
    case maximumDepth
    case deadEnd
}

/// A sampled behavior is never a proof that its unexplored branches satisfy a property.
public enum NativeSimulationResult<Machine: StateMachine>: Sendable {
    case counterexample(SafetyCounterexample<Machine>)
    case temporalCounterexample(property: Machine.Property,
        witness: FairLassoWitness<Machine.Snapshot, Machine.Action?>,
        trace: [(action: Machine.Action?, state: Machine.Snapshot)])
    case inconclusive(trace: [(action: Machine.Action?, state: Machine.Snapshot)], reason: SimulationStopReason)
}

/// A sampled invocation and its outcome. An inconclusive sample leaves unvisited behaviors unchecked.
public struct NativeSimulationReport<Machine: StateMachine>: Sendable {
    public let outcome: NativeSimulationResult<Machine>
    /// Candidates supplied to the sampler before state constraints are applied.
    public let startingSnapshots: [Machine.Snapshot]
    public let checking: ModelChecks<Machine.Property>
    public let behavior: ModelBehavior
    public let startingSelection: NativeStartingSelection
    /// VIEW settings for graph traversal. Random walks use concrete snapshots.
    public let configuredViewName: String?
    public let configuredViewOperator: String?
    public let hasActionConstraint: Bool
    /// Nil when the machine provides no declaration metadata.
    public let hasStateConstraint: Bool?
    /// Candidate occurrences rejected during initial admission and sampled walks.
    public let exclusions: NativeConstraintExclusions
    /// The trace budget. A decisive finding can return sooner.
    public let maximumTraces: Int
    public let maximumDepth: Int
    /// Walks that produced a result. An invariant violation during initial admission occurs before any walk.
    public let completedTraces: Int
    /// Scopes supplied to the sampler, independently of whether it reached temporal analysis.
    public let suppliedFairness: [CheckReport<Machine>.FairnessScope]
}

/// Samples generated-machine transitions without deduplicating revisited states.
public enum MachineSimulator {
    public static func run<Machine: StateMachine, Generator: RandomNumberGenerator>(
        initialMachines: [Machine], maximumDepth: Int, traceCount: Int = 1,
        checking: ModelChecks<Machine.Property>, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        try runConfigured(initialMachines: initialMachines, maximumDepth: maximumDepth,
            traceCount: traceCount, checking: checking, behavior: .specification,
            fairness: nil, using: &generator)
    }

    package static func runConfigured<Machine: StateMachine, Generator: RandomNumberGenerator>(
        initialMachines: [Machine], maximumDepth: Int, traceCount: Int = 1,
        checking: ModelChecks<Machine.Property>, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?,
        onTrace: ((NativeSimulationResult<Machine>) throws -> Void)? = nil,
        onCompletion: ((Int, NativeConstraintExclusions) -> Void)? = nil,
        using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        guard checking.globalFreeze == nil else { throw ExplorationError.unsupportedActionSampling }
        guard traceCount > 0 else { throw ExplorationError.invalidSimulationTraceCount(traceCount) }
        guard maximumDepth > 0 else { throw ExplorationError.invalidSimulationDepth(maximumDepth) }
        // Order and termination belong to the generated control machine: admission, how many walks
        // run, how deep one goes, and how a walk and the run end. A step taken out of order throws.
        // The random source and evaluation of the author's machine stay here.
        var control = try SimulationControl.Machine.makeMachine(
            configuration: .init(traceCount: traceCount, maximumDepth: maximumDepth))
        var exclusions: NativeConstraintExclusions? = onCompletion == nil ? nil : .init()
        do {
            let result = try runControlled(initialMachines: initialMachines, limits: (maximumDepth, traceCount),
                checking: checking, behavior: behavior, fairness: fairness,
                onTrace: onTrace, control: &control, exclusions: &exclusions, using: &generator)
            if let exclusions { onCompletion?(control.state.tracesDone, exclusions) }
            return result
        } catch {
            // A throw is a step too: the failure action of the phase it interrupts. A run that
            // found no initial state has already ended.
            switch control.state.phase {
            case .admitting: try control._step(.initialFailure)
            case .walking: try control._step(.walkFailure)
            case .finishing: try control._step(.finishFailure)
            case .reporting: try control._step(.reportFailure)
            case .ready, .done: break
            }
            throw error
        }
    }

    private typealias TemporalSafety<Machine: StateMachine> = [
        (property: Machine.Property, predicates: [@Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool])
    ]

    private static func temporalSafetyFailures<Machine: StateMachine>(
        _ safety: TemporalSafety<Machine>, from source: Machine, to target: Machine
    ) throws -> [Machine.Property] {
        try safety.compactMap { property, predicates in
            try predicates.contains { try !$0(source.snapshot, target.snapshot) } ? property : nil
        }
    }

    private static func candidateFailures<Machine: StateMachine>(
        from source: Machine, to successor: Machine, checking properties: Set<Machine.Property>, level: Int,
        temporalSafety: TemporalSafety<Machine>
    ) throws -> [Machine.Property] {
        var failures: [Machine.Property] = []
        for claim in AdmissionPolicy.sampledClaims() {
            switch claim {
            case .invariant:
                failures.append(contentsOf: try successor.violatedInvariants(checking: properties, atLevel: level))
            case .temporal:
                failures.append(contentsOf: try temporalSafetyFailures(temporalSafety, from: source, to: successor))
            case .reachability:
                throw ExplorationError.configurationMismatch
            }
        }
        return failures
    }

    private static func runControlled<Machine: StateMachine, Generator: RandomNumberGenerator>(
        initialMachines: [Machine], limits: (maximumDepth: Int, traceCount: Int),
        checking: ModelChecks<Machine.Property>, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?,
        onTrace: ((NativeSimulationResult<Machine>) throws -> Void)?,
        control: inout SimulationControl.Machine, exclusions: inout NativeConstraintExclusions?, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        guard let first = initialMachines.first else {
            try control._step(.noInitialStates)
            throw ExplorationError.noInitialStates
        }
        let selectedFairness = behavior == .specification ? try (fairness ?? first.fairnessConditions()) : []
        let temporal = try first.temporalProperties(checking: checking.properties)
        if let unsupported = checking.properties.subtracting(Machine.invariantProperties).subtracting(temporal.keys)
            .map({ Machine.formalPropertyNames[$0] ?? String(reflecting: $0) }).sorted().first {
            throw ExplorationError.unsupportedValidationProperty(unsupported)
        }
        let temporalSafety: TemporalSafety<Machine> = temporal.keys.sorted {
            (Machine.formalPropertyNames[$0] ?? String(reflecting: $0))
                < (Machine.formalPropertyNames[$1] ?? String(reflecting: $1))
        }.compactMap { property in
            let predicates = temporal[property]?.safetyPredicates ?? []
            return predicates.isEmpty ? nil : (property, predicates)
        }
        var initialContext = CheckingContext(registers: try first.initialCheckingRegisters())
        try initialContext.advanceLevel()
        var eligibleInitial: [Machine] = []
        for machine in initialMachines {
            guard machine.hasSameConfiguration(as: first) else { throw ExplorationError.configurationMismatch }
            guard try machine.assumptionsHold() else { throw ExplorationError.assumptionViolated }
            let failures = try candidateFailures(from: machine, to: machine, checking: checking.properties,
                level: initialContext.level, temporalSafety: temporalSafety).map(SafetyViolation.invariant)
            if AdmissionPolicy.sampledAfterClaims(failed: !failures.isEmpty, permitted: true) == .violation {
                let result: NativeSimulationResult<Machine> = .counterexample(.init(
                    violations: failures, trace: [(nil, machine.snapshot)], checking: checking,
                    configurationSource: first))
                try control._step(.initialViolation)
                try onTrace?(result)
                try control._step(.returnResult)
                return result
            }
            if try machine.satisfiesStateConstraint() {
                try control._step(.admitInitial)
                eligibleInitial.append(machine)
            } else {
                exclusions?.initialStateCandidates += 1
            }
        }
        guard !eligibleInitial.isEmpty else {
            try control._step(.noInitialStates)
            throw ExplorationError.noInitialStates
        }
        try control._step(.finishAdmission)

        var result = try runTrace(initialMachines: eligibleInitial, first: first, maximumDepth: limits.maximumDepth,
            checking: checking, behavior: (behavior, selectedFairness), temporalSafety: temporalSafety,
            control: &control, exclusions: &exclusions, using: &generator)
        try onTrace?(result)
        while SimulationControl.canContinue(result: control.state.result, tracesDone: control.state.tracesDone,
                                            traceCount: limits.traceCount) {
            try control._step(.continueRun)
            result = try runTrace(initialMachines: eligibleInitial, first: first, maximumDepth: limits.maximumDepth,
                checking: checking, behavior: (behavior, selectedFairness), temporalSafety: temporalSafety,
                control: &control, exclusions: &exclusions, using: &generator)
            try onTrace?(result)
        }
        try control._step(.returnResult)
        return result
    }

    /// Inspect one action in yield order. Raw failures take precedence over constraint admission.
    private static func inspectAction<Machine: StateMachine>(
        _ action: Machine.Action, from machine: Machine, configurationSource: Machine,
        checking properties: Set<Machine.Property>, successorLevel: Int, temporalSafety: TemporalSafety<Machine>,
        context: inout CheckingContext<Machine.CheckingRegisters>, exclusions: inout NativeConstraintExclusions?
    ) throws -> (hasRawSuccessor: Bool, eligible: [Machine], failure: (Machine.Snapshot, [Machine.Property])?) {
        var eligible: [Machine] = []
        var failure: (Machine.Snapshot, [Machine.Property])?
        func inspect(_ successor: Machine, permitted: Bool) throws -> Bool {
            guard successor.hasSameConfiguration(as: configurationSource) else {
                throw ExplorationError.configurationMismatch
            }
            let failures = try candidateFailures(from: machine, to: successor, checking: properties,
                level: successorLevel, temporalSafety: temporalSafety)
            switch AdmissionPolicy.sampledAfterClaims(failed: !failures.isEmpty, permitted: permitted) {
            case .violation:
                failure = (successor.snapshot, failures)
                return false
            case .stateConstraint:
                if try successor.satisfiesStateConstraint() {
                    eligible.append(successor)
                } else {
                    exclusions?.successorStateCandidates += 1
                }
            case .actionBoundary:
                break
            }
            return true
        }
        let hasRawSuccessor: Bool
        if Machine.hasActionConstraint {
            let candidates = try machine.successors(for: action, checking: &context)
            hasRawSuccessor = !candidates.isEmpty
            for successor in candidates {
                let permitted = try machine.satisfiesActionConstraint(to: successor, checking: &context)
                if !permitted { exclusions?.actionCandidates += 1 }
                if try !inspect(successor, permitted: permitted) { break }
            }
        } else {
            hasRawSuccessor = try machine.visitSuccessors(for: action, checking: &context) { successor in
                try inspect(successor, permitted: true)
            }
        }
        return (hasRawSuccessor, eligible, failure)
    }

    private static func runTrace<Machine: StateMachine, Generator: RandomNumberGenerator>(
        initialMachines: [Machine], first: Machine, maximumDepth: Int, checking: ModelChecks<Machine.Property>,
        behavior: (mode: ModelBehavior, fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]),
        temporalSafety: TemporalSafety<Machine>,
        control: inout SimulationControl.Machine, exclusions: inout NativeConstraintExclusions?, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        try control._step(.startTrace)
        var context = CheckingContext(registers: try first.initialCheckingRegisters())
        try context.advanceLevel()
        let initialIndex = SimulationControl.sampleIndex(count: initialMachines.count,
            rank: Int.random(in: 0..<initialMachines.count, using: &generator))
        var machine = initialMachines[initialIndex]
        var trace: [(action: Machine.Action?, state: Machine.Snapshot)] = [(nil, machine.snapshot)]
        var traceMachines = [machine]
        var traceContexts = [context]
        while SimulationControl.hasDepthRemaining(depth: control.state.depth, limit: maximumDepth) {
            try Task.checkCancellation()
            let (nextLevel, overflow) = context.level.addingReportingOverflow(1)
            guard !overflow else { throw ExplorationError.levelOverflow }
            var actions = try machine.actionCandidates()
            actions.shuffle(using: &generator)
            var selected: (action: Machine.Action, successors: [Machine])?
            for action in actions {
                let observed = try inspectAction(action, from: machine, configurationSource: first,
                    checking: checking.properties, successorLevel: nextLevel, temporalSafety: temporalSafety,
                    context: &context, exclusions: &exclusions)
                try control._step(.inspectAction(raw: observed.hasRawSuccessor,
                    violation: observed.failure != nil, hasEligible: !observed.eligible.isEmpty))
                if control.state.inspection == .violation {
                    guard let (boundary, failures) = observed.failure else { throw ExplorationError.configurationMismatch }
                    try control._step(.successorViolation)
                    return .counterexample(.init(violations: failures.map(SafetyViolation.invariant),
                        trace: trace + [(action, boundary)], checking: checking, configurationSource: first))
                }
                if control.state.inspection == .selected {
                    selected = (action, observed.eligible)
                    break
                }
            }
            guard let selected else {
                let stopped = checking.checkDeadlock ? try machine._isStopped(hasSuccessor: control.state.rawSuccessorSeen) : false
                if SimulationControl.exhausted(checkDeadlock: checking.checkDeadlock, stopped: stopped) == .deadlock {
                    try control._step(.deadlock)
                    return .counterexample(.init(violations: [.deadlock], trace: trace, checking: checking,
                        configurationSource: first))
                }
                try control._step(.deadEnd)
                return try finishTrace(trace, reason: .deadEnd, first: first,
                    checking: checking, behavior: behavior.mode, fairness: behavior.fairness,
                    machines: traceMachines, contexts: traceContexts, control: &control)
            }
            let successorIndex = SimulationControl.sampleIndex(count: selected.successors.count,
                rank: Int.random(in: 0..<selected.successors.count, using: &generator))
            machine = selected.successors[successorIndex]
            trace.append((selected.action, machine.snapshot))
            try context.advanceLevel()
            traceMachines.append(machine)
            traceContexts.append(context)
            try control._step(.step)
        }
        try control._step(.reachMaximumDepth)
        return try finishTrace(trace, reason: .maximumDepth, first: first,
            checking: checking, behavior: behavior.mode, fairness: behavior.fairness,
            machines: traceMachines, contexts: traceContexts, control: &control)
    }

    private static func finishTrace<Machine: StateMachine>(
        _ trace: [(action: Machine.Action?, state: Machine.Snapshot)], reason: SimulationStopReason,
        first: Machine, checking: ModelChecks<Machine.Property>, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        machines: [Machine], contexts: [CheckingContext<Machine.CheckingRegisters>],
        control: inout SimulationControl.Machine
    ) throws -> NativeSimulationResult<Machine> {
        let selected = try first.temporalProperties(checking: checking.properties)
        guard SimulationControl.analyzeTemporal(hasClaims: !selected.isEmpty, specification: behavior == .specification) else {
            try control._step(.finishInconclusive)
            return .inconclusive(trace: trace, reason: reason)
        }
        let enabledness = try fairness.isEmpty ? nil : fairEnabledness(
            machines: machines, contexts: contexts, fairness: fairness, first: first)
        if !SimulationControl.hasFairnessEvidence(needsFairness: !fairness.isEmpty, available: enabledness != nil) {
            try control._step(.finishInconclusive)
            return .inconclusive(trace: trace, reason: reason)
        }
        // The trace as a graph: states numbered in the order the trace first visits them.
        var ids: [Machine.Snapshot: Int] = [:]
        var states: [Machine.Snapshot] = []
        for step in trace where ids[step.state] == nil {
            ids[step.state] = states.count
            states.append(step.state)
        }
        var edges = Array(repeating: [(action: Machine.Action, target: Int)](), count: states.count)
        for index in trace.indices.dropFirst() {
            guard let action = trace[index].action else { throw ExplorationError.configurationMismatch }
            edges[ids[trace[index - 1].state]!].append((action, ids[trace[index].state]!))
        }
        var capture = ReachabilityGraphCapture<Machine>()
        for (id, state) in states.enumerated() {
            try capture.observe(.state(id: id, snapshot: state, initial: id == 0, predecessor: nil, action: nil))
        }
        for (source, successors) in edges.enumerated() {
            for edge in successors { try capture.observe(.edge(source: source, action: edge.action, target: edge.target)) }
        }
        let graph = try ReachabilityGraph(machine: first, capture: capture,
            checking: .init(properties: Set(selected.keys), checkDeadlock: false), behavior: behavior,
            fairness: fairness, enabledness: enabledness.map { values in
                fairness.indices.map { scope in states.map { values[scope]![$0]! } }
            }, stateComparison: .exact, searchIdentity: .fullSnapshot)
        let results = graph.temporalResults
        for property in selected.keys.sorted(by: {
            (Machine.formalPropertyNames[$0] ?? String(reflecting: $0))
                < (Machine.formalPropertyNames[$1] ?? String(reflecting: $1))
        }) {
            let result = results[property]
            let available = result != nil && result?.status != .unavailable
            switch SimulationControl.temporalVerdict(available: available, violated: result?.status == .violated) {
            case .unavailable:
                throw ExplorationError.unsupportedValidationProperty(
                    Machine.formalPropertyNames[property] ?? String(reflecting: property))
            case .violated:
                guard let witness = result?.witness else { throw ExplorationError.configurationMismatch }
                try control._step(.temporalViolation)
                return .temporalCounterexample(property: property, witness: witness, trace: trace)
            case .keepLooking:
                break
            }
        }
        try control._step(.finishInconclusive)
        return .inconclusive(trace: trace, reason: reason)
    }

    private static func fairEnabledness<Machine: StateMachine>(
        machines: [Machine], contexts: [CheckingContext<Machine.CheckingRegisters>],
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>], first: Machine
    ) throws -> [Int: [Machine.Snapshot: Bool]]? {
        guard machines.count == contexts.count else { throw ExplorationError.configurationMismatch }
        var enabledness = Dictionary(uniqueKeysWithValues: fairness.indices.map {
            ($0, [Machine.Snapshot: Bool]())
        })
        for (machine, context) in zip(machines, contexts) {
            var enabled = Array(repeating: false, count: fairness.count)
            for action in try machine.actionCandidates() {
                guard fairness.contains(where: { $0.matches(action) }) else { continue }
                var probe = context
                _ = try machine.visitSuccessors(for: action, checking: &probe) { successor in
                    guard successor.hasSameConfiguration(as: first) else {
                        throw ExplorationError.configurationMismatch
                    }
                    for (index, condition) in fairness.enumerated()
                        where !enabled[index] && condition.matches(action) {
                        enabled[index] = try condition.changes?(machine.snapshot, successor.snapshot)
                            ?? (machine.snapshot != successor.snapshot)
                    }
                    return !enabled.allSatisfy { $0 }
                }
                if enabled.allSatisfy({ $0 }) { break }
            }
            for index in fairness.indices {
                let previous = enabledness[index]?[machine.snapshot]
                if !SimulationControl.consistentEnabledness(observed: previous != nil, previous: previous ?? false,
                                                            current: enabled[index]) {
                    return nil
                }
                enabledness[index, default: [:]][machine.snapshot] = enabled[index]
            }
        }
        return enabledness
    }
}
