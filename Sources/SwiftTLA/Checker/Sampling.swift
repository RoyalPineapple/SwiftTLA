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

/// Samples generated-machine transitions without deduplicating revisited states.
public enum MachineSimulator {
    public static func run<Machine: StateMachine, Generator: RandomNumberGenerator>(
        initialMachines: [Machine], maximumDepth: Int, traceCount: Int = 1,
        checking: ModelChecks<Machine.Property>, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        try Sampling.run(initialMachines: initialMachines, maximumDepth: maximumDepth,
            traceCount: traceCount, checking: checking, behavior: .specification,
            fairness: nil, using: &generator)
    }
}

/// The host supplies draws and typed observations. The authored controller consumes them in order.
package enum Sampling {
    package static func run<Machine: StateMachine, Generator: RandomNumberGenerator>(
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
            let result = try sample(initialMachines, checking: checking, behavior: behavior, fairness: fairness,
                onTrace: onTrace, control: &control, exclusions: &exclusions, using: &generator)
            if let exclusions { onCompletion?(control.state.tracesDone, exclusions) }
            return result
        } catch {
            // A throw is a step too: the failure action of the phase it interrupts. A run that
            // found no initial state has already ended.
            switch control.state.phase {
            case .admitting: try control.step(.initialFailure)
            case .walking: try control.step(.walkFailure)
            case .finishing: try control.step(.finishFailure)
            case .reporting: try control.step(.reportFailure)
            case .ready, .done: break
            }
            throw error
        }
    }

    private typealias TemporalSafety<Machine: StateMachine> = [
        (property: Machine.Property, finite: FiniteSafety<Machine.Snapshot>)
    ]

    private static func temporalSafetyFailures<Machine: StateMachine>(
        _ safety: TemporalSafety<Machine>, from source: Machine?, to target: Machine
    ) throws -> [Machine.Property] {
        guard !safety.isEmpty else { return [] }
        let occurrence = FiniteOccurrence()
        return try safety.compactMap { property, finite in
            try finite.observe(from: source?.snapshot, to: target.snapshot, in: occurrence).last == false ? property : nil
        }
    }

    private static func candidateFailures<Machine: StateMachine>(
        from source: Machine?, to successor: Machine, checking properties: Set<Machine.Property>, level: Int,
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

    private static func sample<Machine: StateMachine, Generator: RandomNumberGenerator>(
        _ initialMachines: [Machine],
        checking: ModelChecks<Machine.Property>, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?,
        onTrace: ((NativeSimulationResult<Machine>) throws -> Void)?,
        control: inout SimulationControl.Machine, exclusions: inout NativeConstraintExclusions?, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        guard let first = initialMachines.first else {
            try control.step(.noInitialStates)
            throw ExplorationError.noInitialStates
        }
        let selectedFairness = behavior == .specification ? try (fairness ?? first.fairnessConditions()) : []
        let temporal = try first.temporalProperties(checking: checking.properties)
        if let unsupported = checking.properties.subtracting(Machine.invariantProperties).subtracting(temporal.keys)
            .map({ Machine.formalPropertyNames[$0] ?? String(reflecting: $0) }).sorted().first {
            throw ExplorationError.unsupportedValidationProperty(unsupported)
        }
        let order = temporal.keys.sorted {
            (Machine.formalPropertyNames[$0] ?? String(reflecting: $0))
                < (Machine.formalPropertyNames[$1] ?? String(reflecting: $1))
        }
        let safety: TemporalSafety<Machine> = order.compactMap { property in
            guard let condition = temporal[property] else { return nil }
            let finite = FiniteSafety<Machine.Snapshot>(condition)
            return finite.predicates.isEmpty ? nil : (property, finite)
        }
        var initialContext = CheckingContext(registers: try first.initialCheckingRegisters())
        try initialContext.advanceLevel()
        var eligibleInitial: [Machine] = []
        for machine in initialMachines {
            guard machine.hasSameConfiguration(as: first) else { throw ExplorationError.configurationMismatch }
            guard try machine.assumptionsHold() else { throw ExplorationError.assumptionViolated }
            let failures = try candidateFailures(from: nil, to: machine, checking: checking.properties,
                level: initialContext.level, temporalSafety: safety).map(SafetyViolation.invariant)
            if AdmissionPolicy.sampledAfterClaims(failed: !failures.isEmpty, permitted: true) == .violation {
                let result: NativeSimulationResult<Machine> = .counterexample(.init(
                    violations: failures, trace: [(nil, machine.snapshot)], checking: checking,
                    configurationSource: first))
                try control.step(.initialViolation)
                try onTrace?(result)
                try control.step(.returnResult)
                return result
            }
            if try machine.satisfiesStateConstraint() {
                try control.step(.admitInitial)
                eligibleInitial.append(machine)
            } else {
                exclusions?.initialStateCandidates += 1
            }
        }
        guard control.state.eligible else {
            try control.step(.noInitialStates)
            throw ExplorationError.noInitialStates
        }
        try control.step(.finishAdmission)

        let claims = SampleClaims<Machine>(order: order, conditions: temporal, safety: safety,
            fairness: selectedFairness, specification: behavior == .specification)
        while true {
            try control.step(.startTrace)
            let result = try walk(from: eligibleInitial, first: first, checking: checking, claims: claims,
                control: &control, exclusions: &exclusions, using: &generator)
            try onTrace?(result)
            if SimulationControl.canContinue(result: control.state.result, tracesDone: control.state.tracesDone,
                                             traceCount: control.configuration.traceCount) {
                try control.step(.continueRun)
            } else {
                try control.step(.returnResult)
                return result
            }
        }
    }

    private struct SampleClaims<Machine: StateMachine> {
        let order: [Machine.Property]
        let conditions: [Machine.Property: ClaimRows<Machine>.Condition]
        let safety: TemporalSafety<Machine>
        let fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]
        let specification: Bool

        var needsAnalysis: Bool {
            SimulationControl.analyzeTemporal(hasClaims: !order.isEmpty, specification: specification)
        }
    }

    /// A sampled walk visits only a shuffled prefix of each row. Remember each
    /// inspected slot, including refusals, so judging fairness never executes
    /// the same binding twice. Visits with equal snapshots may have different
    /// checking contexts.
    private struct SampledVisit<Machine: StateMachine> {
        let machine: Machine
        let context: CheckingContext<Machine.CheckingRegisters>
        let actions: [Machine.Action]
        var observed: [Int: [Machine.Snapshot]] = [:]
    }

    /// Inspect one action in yield order. Raw failures take precedence over constraint admission.
    private static func inspectAction<Machine: StateMachine>(
        _ action: Machine.Action, from machine: Machine, configurationSource: Machine,
        checking properties: Set<Machine.Property>, successorLevel: Int, temporalSafety: TemporalSafety<Machine>,
        context: inout CheckingContext<Machine.CheckingRegisters>, exclusions: inout NativeConstraintExclusions?,
        raw: inout [Machine.Snapshot]?
    ) throws -> (hasRawSuccessor: Bool, eligible: [Machine], failure: (Machine.Snapshot, [Machine.Property])?) {
        var eligible: [Machine] = []
        var failure: (Machine.Snapshot, [Machine.Property])?
        func inspect(_ successor: Machine, permitted: Bool) throws -> Bool {
            guard successor.hasSameConfiguration(as: configurationSource) else {
                throw ExplorationError.configurationMismatch
            }
            raw?.append(successor.snapshot)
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

    private static func walk<Machine: StateMachine, Generator: RandomNumberGenerator>(
        from initialMachines: [Machine], first: Machine, checking: ModelChecks<Machine.Property>,
        claims: SampleClaims<Machine>,
        control: inout SimulationControl.Machine, exclusions: inout NativeConstraintExclusions?, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        var context = CheckingContext(registers: try first.initialCheckingRegisters())
        try context.advanceLevel()
        let initialIndex = SimulationControl.sampleIndex(count: initialMachines.count,
            rank: Int.random(in: 0..<initialMachines.count, using: &generator))
        var machine = initialMachines[initialIndex]
        var path = SamplePath<Machine>(start: machine.snapshot)
        while SimulationControl.hasDepthRemaining(depth: control.state.depth, limit: control.configuration.maximumDepth) {
            try Task.checkCancellation()
            let (nextLevel, overflow) = context.level.addingReportingOverflow(1)
            guard !overflow else { throw ExplorationError.levelOverflow }
            let actions = try machine.actionCandidates()
            var visit = !claims.needsAnalysis || claims.fairness.isEmpty ? nil : SampledVisit(machine: machine, context: context, actions: actions)
            let order = actions.indices.shuffled(using: &generator)
            var selected: (action: Machine.Action, successors: [Machine])?
            for slot in order {
                let action = actions[slot]
                var raw: [Machine.Snapshot]? = visit == nil ? nil : []
                let observed = try inspectAction(action, from: machine, configurationSource: first,
                    checking: checking.properties, successorLevel: nextLevel, temporalSafety: claims.safety,
                    context: &context, exclusions: &exclusions, raw: &raw)
                if let raw { visit?.observed[slot] = raw }
                try control.step(.inspectAction(raw: observed.hasRawSuccessor,
                    violation: observed.failure != nil, hasEligible: !observed.eligible.isEmpty))
                if control.state.inspection == .violation {
                    guard let (boundary, failures) = observed.failure else { throw ExplorationError.configurationMismatch }
                    try control.step(.successorViolation)
                    return .counterexample(.init(violations: failures.map(SafetyViolation.invariant),
                        trace: path.trace + [(action, boundary)], checking: checking, configurationSource: first))
                }
                if control.state.inspection == .selected {
                    selected = (action, observed.eligible)
                    break
                }
            }
            if let visit { path.visits.append(visit) }
            guard let selected else {
                let stopped = checking.checkDeadlock ? try machine._isStopped(hasSuccessor: control.state.rawSuccessorSeen) : false
                if SimulationControl.exhausted(checkDeadlock: checking.checkDeadlock, stopped: stopped) == .deadlock {
                    try control.step(.deadlock)
                    return .counterexample(.init(violations: [.deadlock], trace: path.trace, checking: checking,
                        configurationSource: first))
                }
                try control.step(.deadEnd)
                break
            }
            let successorIndex = SimulationControl.sampleIndex(count: selected.successors.count,
                rank: Int.random(in: 0..<selected.successors.count, using: &generator))
            machine = selected.successors[successorIndex]
            path.append(selected.action, machine.snapshot)
            try context.advanceLevel()
            try control.step(.step)
        }
        if control.state.phase == .walking { try control.step(.reachMaximumDepth) }
        return try conclude(path, claims: claims, first: first, terminal: machine, context: context, control: &control)
    }

    /// One authoritative sequence of sampled occurrences. The source rows
    /// contain references into that sequence in the order each move arrived.
    /// A repeat gets another visit and checking context, even when it closes a loop.
    private struct SamplePath<Machine: StateMachine> {
        private var ids: [Machine.Snapshot: Int]
        private(set) var states: [Machine.Snapshot]
        private var outgoing: [[Int]] = [[]]
        private var moves: [(action: Machine.Action, target: Int)] = []
        var visits: [SampledVisit<Machine>] = []

        init(start: Machine.Snapshot) {
            states = [start]
            ids = [start: 0]
        }

        mutating func append(_ action: Machine.Action, _ state: Machine.Snapshot) {
            let from = moves.last?.target ?? 0
            let target = ids[state] ?? states.count
            if target == states.count {
                ids[state] = target
                states.append(state)
                outgoing.append([])
            }
            outgoing[from].append(moves.count)
            moves.append((action, target))
        }

        var trace: [(action: Machine.Action?, state: Machine.Snapshot)] {
            [(nil, states[0])] + moves.map { ($0.action, states[$0.target]) }
        }

        /// A visit addresses its source before a move, or the final snapshot at the depth limit.
        func source(of visit: Int) -> Int { visit == 0 ? 0 : moves[visit - 1].target }

        func rows(fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
                  enabledness: [[Bool]]?) -> ClaimRows<Machine> {
            var offsets = [0]
            var actions: [Machine.Action] = []
            var targets: [Int] = []
            actions.reserveCapacity(moves.count)
            targets.reserveCapacity(moves.count)
            for slots in outgoing {
                for slot in slots {
                    actions.append(moves[slot].action)
                    targets.append(moves[slot].target + 1)
                }
                offsets.append(targets.count)
            }
            return ClaimRows(topology: .init(count: states.count, offsets: offsets, targets: targets, initial: [1]),
                snapshots: states, actions: actions, redirects: [], fairness: fairness, enabledness: enabledness)
        }
    }

    private static func conclude<Machine: StateMachine>(
        _ path: SamplePath<Machine>, claims: SampleClaims<Machine>, first: Machine, terminal: Machine,
        context: CheckingContext<Machine.CheckingRegisters>, control: inout SimulationControl.Machine
    ) throws -> NativeSimulationResult<Machine> {
        let reason: SimulationStopReason = control.state.result == .maximumDepth ? .maximumDepth : .deadEnd
        if claims.needsAnalysis {
            let evidence = try claims.fairness.isEmpty ? nil : enabledness(
                path, terminal: reason == .maximumDepth ? terminal : nil, context: context,
                fairness: claims.fairness, first: first)
            if SimulationControl.hasFairnessEvidence(needsFairness: !claims.fairness.isEmpty, available: evidence != nil) {
                var rows = path.rows(fairness: claims.fairness, enabledness: evidence)
                for property in claims.order {
                    guard let condition = claims.conditions[property] else { throw ExplorationError.configurationMismatch }
                    // The controller would already have stopped before appending a failed
                    // finite candidate. A completed sample contains only positive finite observations.
                    let analysis = try rows.evaluateClaim(condition, receipt: .init()).analysis
                    switch SimulationControl.temporalVerdict(available: analysis != nil && analysis?.status != .unavailable,
                                                              violated: analysis?.status == .violated) {
                    case .unavailable:
                        throw ExplorationError.unsupportedValidationProperty(
                            Machine.formalPropertyNames[property] ?? String(reflecting: property))
                    case .violated:
                        guard let witness = analysis?.witness else { throw ExplorationError.configurationMismatch }
                        try control.step(.temporalViolation)
                        return .temporalCounterexample(property: property, witness: witness, trace: path.trace)
                    case .keepLooking:
                        break
                    }
                }
            }
        }
        try control.step(.finishInconclusive)
        return .inconclusive(trace: path.trace, reason: reason)
    }

    /// The omitted arm of a constrained step can keep fairness enabled. Only inspect
    /// unobserved bindings, in declaration order, and include a depth-limited terminal
    /// only after all earlier observations agree.
    private static func enabledness<Machine: StateMachine>(
        _ path: SamplePath<Machine>, terminal: Machine?, context: CheckingContext<Machine.CheckingRegisters>,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>], first: Machine
    ) throws -> [[Bool]]? {
        func observations(at visit: SampledVisit<Machine>) throws -> [Bool] {
            let machine = visit.machine
            var enabled = Array(repeating: false, count: fairness.count)
            // Fairness observes the original order, independent of sample order.
            for (slot, action) in visit.actions.enumerated() {
                guard fairness.contains(where: { $0.matches(action) }) else { continue }
                func inspect(_ successor: Machine.Snapshot) throws -> Bool {
                    for (index, condition) in fairness.enumerated()
                        where !enabled[index] && condition.matches(action) {
                        enabled[index] = try condition.changes?(machine.snapshot, successor)
                            ?? Machine._moves(from: machine.snapshot, to: successor)
                    }
                    return !enabled.allSatisfy { $0 }
                }
                if let observed = visit.observed[slot] {
                    for successor in observed {
                        if try !inspect(successor) { break }
                    }
                } else {
                    var probe = visit.context
                    _ = try machine.visitSuccessors(for: action, checking: &probe) { successor in
                        guard successor.hasSameConfiguration(as: first) else {
                            throw ExplorationError.configurationMismatch
                        }
                        return try inspect(successor.snapshot)
                    }
                }
                if enabled.allSatisfy({ $0 }) { break }
            }
            return enabled
        }

        var enabled = Array(repeating: Array(repeating: false, count: path.states.count), count: fairness.count)
        var recorded: Set<Int> = []
        func record(_ visit: SampledVisit<Machine>, at position: Int) throws -> Bool {
            let row = path.source(of: position)
            let values = try observations(at: visit)
            let observed = !recorded.insert(row).inserted
            for scope in fairness.indices {
                guard SimulationControl.consistentEnabledness(observed: observed, previous: enabled[scope][row],
                                                              current: values[scope]) else { return false }
                enabled[scope][row] = values[scope]
            }
            return true
        }
        for (index, visit) in path.visits.enumerated() {
            guard try record(visit, at: index) else { return nil }
        }
        if let terminal {
            let last = SampledVisit(machine: terminal, context: context, actions: try terminal.actionCandidates())
            guard try record(last, at: path.visits.count) else { return nil }
        }
        return enabled
    }
}
