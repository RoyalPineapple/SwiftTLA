/// Why a sampled behavior stopped without establishing any selected check.
public enum SimulationStopReason: Equatable, Sendable {
    case maximumDepth
    case deadEnd
}

/// One concrete visit in a sampled behavior. A violating boundary is also a visit.
public struct SampledStep<Machine: StateMachine>: Sendable {
    public let action: Machine.Action?
    public let state: Machine.Identity
    /// One-based action candidate in declaration order. The initial visit has no action.
    public let slot: Int?
    /// One-based raw success within the action, or the original initial candidate number.
    public let ordinal: Int
    package let receipt: TurnReceipt?

    public var inside: Int? { receipt?.inside }
    public var outputs: [TransitionEffectObservation] { receipt?.outputs ?? [] }
    public var reply: TransitionEffectObservation? { receipt?.reply }
}

/// A sampled behavior is never a proof that its unexplored branches satisfy a property.
public enum NativeSimulationResult<Machine: StateMachine>: Sendable {
    case counterexample(SafetyCounterexample<Machine>)
    case temporalCounterexample(property: Machine.Property,
        witness: FairLassoWitness<Machine.Identity, Machine.Action?>,
        trace: [SampledStep<Machine>])
    case inconclusive(trace: [SampledStep<Machine>], reason: SimulationStopReason)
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
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]?,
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
        var control = try SimulationControl(
            configuredWith: .init(traceCount: traceCount, maximumDepth: maximumDepth))
        var exclusions: NativeConstraintExclusions? = onCompletion == nil ? nil : .init()
        do {
            let result = try sample(initialMachines, checking: checking, behavior: behavior, fairness: fairness,
                onTrace: onTrace, control: &control, exclusions: &exclusions, using: &generator)
            if let exclusions { onCompletion?(control.tracesDone, exclusions) }
            return result
        } catch {
            // A throw is a step too: the failure action of the phase it interrupts. A run that
            // found no initial state has already ended.
            switch control.phase {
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
        (property: Machine.Property, finite: FiniteSafety<Machine.Identity>)
    ]

    private typealias Arrival<Machine: StateMachine> = (
        source: PendingSource<Machine>, step: SampledStep<Machine>, readings: [Machine.Property: TemporalReadings]
    )

    private static func candidateFailures<Machine: StateMachine>(
        from source: Machine?, to successor: Machine, checking properties: Set<Machine.Property>, level: Int,
        temporalSafety: TemporalSafety<Machine>, readings: inout [Machine.Property: TemporalReadings],
        reading query: _AuthoredCursor.Query
    ) throws -> [Machine.Property] {
        var failures: [Machine.Property] = []
        for claim in AdmissionPolicy.sampledClaims() {
            switch claim {
            case .invariant:
                failures.append(contentsOf: try successor.violatedInvariants(checking: properties, atLevel: level, reading: query))
            case .temporal:
                for (property, finite) in temporalSafety {
                    let failure = try finite.firstFailure(from: source?.snapshot, to: successor.snapshot, reading: query) {
                        readings[property] = $0
                    }
                    if failure != nil { failures.append(property) }
                }
            case .reachability:
                throw ComposedRefusal(action: "reachability requested during sampling")
            }
        }
        return failures
    }

    private static func sample<Machine: StateMachine, Generator: RandomNumberGenerator>(
        _ initialMachines: [Machine],
        checking: ModelChecks<Machine.Property>, behavior: ModelBehavior,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]?,
        onTrace: ((NativeSimulationResult<Machine>) throws -> Void)?,
        control: inout SimulationControl, exclusions: inout NativeConstraintExclusions?, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        guard let first = initialMachines.first else {
            try _FixedConfiguration.checkEmptyLeaf(initialMachines)
            try control.step(.noInitialStates)
            throw ExplorationError.noInitialStates
        }
        let selectedFairness = behavior == .specification ? try (fairness ?? first.fairnessConditions()) : []
        let temporal = try first._temporalBindings(checking: checking.properties)
        if let unsupported = checking.properties.subtracting(Machine.invariantProperties).subtracting(temporal.keys)
            .map({ Machine.formalPropertyNames[$0] ?? String(reflecting: $0) }).sorted().first {
            throw ExplorationError.unsupportedValidationProperty(unsupported)
        }
        let order = temporal.keys.sorted {
            (Machine.formalPropertyNames[$0] ?? String(reflecting: $0))
                < (Machine.formalPropertyNames[$1] ?? String(reflecting: $1))
        }
        var safety: TemporalSafety<Machine> = []
        var analysis: TemporalSafety<Machine> = []
        for property in order {
            guard let condition = temporal[property]?.condition else { throw GraphEvidenceError.incompleteObservation }
            let finite = FiniteSafety<Machine.Identity>(bound: condition)
            if !finite.predicates.isEmpty { safety.append((property, finite)) }
            // Every sampled arrival answers these leaves. A completed all-safety
            // sample is inconclusive and cannot demand a fair continuation.
            if !finite.entirelyFinite { analysis.append((property, finite)) }
        }
        var eligibleInitial: [Arrival<Machine>] = []
        for (index, machine) in initialMachines.enumerated() {
            guard machine.hasSameConfiguration(as: first) else { throw ExplorationError.configurationMismatch }
            try _FixedConfiguration.checkStart(machine, first: index == 0)
            let source = PendingSource(machine, order: .sampled)
            var readings: [Machine.Property: TemporalReadings] = [:]
            let failures = try candidateFailures(from: nil, to: machine, checking: checking.properties,
                level: 1, temporalSafety: safety, readings: &readings, reading: source.query).map(SafetyViolation.invariant)
            let start = SampledStep<Machine>(action: nil, state: machine.snapshot, slot: nil, ordinal: index + 1, receipt: nil)
            if AdmissionPolicy.sampledAfterClaims(failed: !failures.isEmpty, permitted: true) == .violation {
                let result: NativeSimulationResult<Machine> = .counterexample(.init(
                    violations: failures, sampled: [start], checking: checking,
                    configurationSource: first))
                try control.step(.initialViolation)
                try onTrace?(result)
                try control.step(.returnResult)
                return result
            }
            if try machine.satisfiesStateConstraint(reading: source.query) {
                try control.step(.admitInitial)
                eligibleInitial.append((source, start, readings))
            } else {
                exclusions?.initialStateCandidates += 1
            }
        }
        guard control.eligible else {
            try control.step(.noInitialStates)
            throw ExplorationError.noInitialStates
        }
        try control.step(.finishAdmission)

        let claims = SampleClaims<Machine>(analysis: analysis, safety: safety,
            fairness: selectedFairness, specification: behavior == .specification)
        while true {
            try control.step(.startTrace)
            let result = try walk(from: &eligibleInitial, first: first, checking: checking, claims: claims,
                control: &control, exclusions: &exclusions, using: &generator)
            try onTrace?(result)
            if SimulationControl.canContinue(result: control.result, tracesDone: control.tracesDone,
                                             traceCount: control.configuration.traceCount) {
                try control.step(.continueRun)
            } else {
                try control.step(.returnResult)
                return result
            }
        }
    }

    private struct SampleClaims<Machine: StateMachine> {
        let analysis: TemporalSafety<Machine>
        let safety: TemporalSafety<Machine>
        let fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>]
        let specification: Bool

        var needsAnalysis: Bool {
            SimulationControl.analyzeTemporal(hasClaims: !analysis.isEmpty, specification: specification)
        }
    }

    /// A sampled walk visits only a shuffled prefix of each row. Remember each
    /// inspected slot, including refusals, so judging fairness never executes
    /// the same binding twice. Two visits to an equal snapshot can inspect different
    /// prefixes of the row.
    private struct SampledVisit<Machine: StateMachine> {
        let source: PendingSource<Machine>
        var machine: Machine { source.machine }
        let actions: [Machine.Action]
        private var observed: [Int: [Machine.Identity]] = [:]
        private let network: (any LinkedIdleSource<Machine.Action>)?

        init(_ source: PendingSource<Machine>) throws {
            self.source = source
            actions = try source.machine.actionCandidates()
            let linked = source.linkedIdle
            network = linked?.sampling == true ? linked : nil
        }

        // Fairness and idle share the same record of inspected slots. Only
        // fairness retains endpoints, and only idle needs the missing actions.
        func finishSampling() {
            network?.finishSampling(actions.indices.compactMap { slot in
                observed[slot] == nil && !Machine._isInput(actions[slot]) ? actions[slot] : nil
            })
        }

        /// One stream supplies the draw and any later demand for a previously
        /// unvisited action. Ordinals count raw bindings, including exclusions.
        mutating func collect(_ slot: Int, retain: Bool,
                              _ visitor: (MachineStep<Machine>, Int) throws -> Bool) throws -> Bool {
            guard observed[slot] == nil else { throw GraphEvidenceError.repeatedSample(slot: slot + 1) }
            var ordinal = 0
            var raw: [Machine.Identity] = []
            let found = try machine.visitOccurrences(for: actions[slot], resuming: source.cursor) { step in
                ordinal += 1
                if retain { raw.append(step.successor.snapshot) }
                return try visitor(step, ordinal)
            }
            if retain || network != nil { observed[slot] = raw }
            return found
        }

        /// The last consumer needs only the raw endpoints, never their admission or a draw.
        mutating func endpoints(_ slot: Int, configurationSource: Machine,
                                _ visitor: (Machine.Identity, Int) throws -> Bool) throws {
            if let row = observed[slot] {
                for (index, state) in row.enumerated() {
                    if try !visitor(state, index + 1) { break }
                }
            } else {
                _ = try collect(slot, retain: false) { step, ordinal in
                    guard step.successor.hasSameConfiguration(as: configurationSource) else {
                        throw ExplorationError.configurationMismatch
                    }
                    return try visitor(step.successor.snapshot, ordinal)
                }
            }
        }
    }

    struct FairnessFacts: Sendable {
        enum Progress: Sendable { case pending, matched, observed(Bool) }
        var enabled: [[Bool]]
        var selected: [[Progress]] = []
    }

    /// Inspect one action in yield order. Raw failures take precedence over constraint admission.
    private static func inspectAction<Machine: StateMachine>(
        _ slot: Int, at visit: inout SampledVisit<Machine>, retain: Bool, configurationSource: Machine,
        checking properties: Set<Machine.Property>, successorLevel: Int, temporalSafety: TemporalSafety<Machine>,
        exclusions: inout NativeConstraintExclusions?
    ) throws -> (hasRawSuccessor: Bool, eligible: [Arrival<Machine>], failure: (SampledStep<Machine>, [Machine.Property])?) {
        var eligible: [Arrival<Machine>] = []
        var failure: (SampledStep<Machine>, [Machine.Property])?
        var admitted = Set<MachineStepKey<Machine>>()
        let source = visit.source
        let machine = source.machine
        let hasRawSuccessor = try visit.collect(slot, retain: retain) { step, ordinal in
            // Silent turns still supply raw stop and fairness evidence.
            guard step.visible else { return true }
            let successor = step.successor
            func capture() -> SampledStep<Machine> {
                .init(action: step.action, state: successor.snapshot, slot: slot + 1, ordinal: ordinal,
                      receipt: step.recordedBinding(retainEmpty: true).receipt)
            }
            let arrival = PendingSource(successor, order: .sampled)
            let query = arrival.query(from: source)
            let permitted = try machine.satisfiesActionConstraint(to: successor, reading: query)
            if !permitted { exclusions?.actionCandidates += 1 }
            guard successor.hasSameConfiguration(as: configurationSource) else {
                throw ExplorationError.configurationMismatch
            }
            var readings: [Machine.Property: TemporalReadings] = [:]
            let failures = try candidateFailures(from: machine, to: successor, checking: properties,
                level: successorLevel, temporalSafety: temporalSafety, readings: &readings, reading: query)
            switch AdmissionPolicy.sampledAfterClaims(failed: !failures.isEmpty, permitted: permitted) {
            case .violation:
                failure = (capture(), failures)
                return false
            case .stateConstraint:
                if try successor.satisfiesStateConstraint(reading: query) {
                    // Each binding gets its own observations, but only distinct steps get a draw.
                    if admitted.insert(MachineStepKey(step)).inserted { eligible.append((arrival, capture(), readings)) }
                } else {
                    exclusions?.successorStateCandidates += 1
                }
            case .actionBoundary:
                break
            }
            return true
        }
        return (hasRawSuccessor, eligible, failure)
    }

    private static func walk<Machine: StateMachine, Generator: RandomNumberGenerator>(
        from initialMachines: inout [Arrival<Machine>], first: Machine, checking: ModelChecks<Machine.Property>,
        claims: SampleClaims<Machine>,
        control: inout SimulationControl, exclusions: inout NativeConstraintExclusions?, using generator: inout Generator
    ) throws -> NativeSimulationResult<Machine> {
        let initialIndex = SimulationControl.sampleIndex(count: initialMachines.count,
            rank: Int.random(in: 0..<initialMachines.count, using: &generator))
        var source = initialMachines[initialIndex].source
        // Only the first draw of this candidate owns its admission evidence.
        // Another trace starts a new visit even at the same concrete state.
        initialMachines[initialIndex].source = PendingSource(source.machine, order: .sampled)
        var path = SamplePath<Machine>(start: initialMachines[initialIndex].step, readings: initialMachines[initialIndex].readings)
        let readiness = claims.needsAnalysis && claims.analysis.contains {
            $0.finite.remaining?.predicates.contains(where: \.needsReadiness) == true
        }
        if claims.needsAnalysis { path.observe(source, readiness: readiness) }
        while SimulationControl.hasDepthRemaining(depth: control.depth, limit: control.configuration.maximumDepth) {
            try Task.checkCancellation()
            let (nextLevel, overflow) = control.depth.addingReportingOverflow(2)
            guard !overflow else { throw ExplorationError.levelOverflow }
            let retain = claims.needsAnalysis && !claims.fairness.isEmpty
            var visit = try SampledVisit(source)
            let order = visit.actions.indices.shuffled(using: &generator)
            var selected: [Arrival<Machine>]?
            for slot in order {
                let observed = try inspectAction(slot, at: &visit, retain: retain, configurationSource: first,
                    checking: checking.properties, successorLevel: nextLevel, temporalSafety: claims.safety,
                    exclusions: &exclusions)
                try control.step(.inspectAction(raw: observed.hasRawSuccessor,
                    violation: observed.failure != nil, hasEligible: !observed.eligible.isEmpty))
                if control.inspection == .violation {
                    guard let (boundary, failures) = observed.failure else { throw GraphEvidenceError.missingWitness }
                    try control.step(.successorViolation)
                    return .counterexample(.init(violations: failures.map(SafetyViolation.invariant),
                        sampled: path.trace + [boundary], checking: checking, configurationSource: first))
                }
                if control.inspection == .selected {
                    selected = observed.eligible
                    break
                }
            }
            if !retain { visit.finishSampling() }
            guard let selected else {
                if retain { path.visits.append(visit) }
                let stopped = checking.checkDeadlock ? try source.machine._isStopped(hasSuccessor: control.rawSuccessorSeen) : false
                if SimulationControl.exhausted(checkDeadlock: checking.checkDeadlock, stopped: stopped) == .deadlock {
                    try control.step(.deadlock)
                    return .counterexample(.init(violations: [.deadlock], sampled: path.trace, checking: checking,
                        configurationSource: first))
                }
                try control.step(.deadEnd)
                break
            }
            let successorIndex = SimulationControl.sampleIndex(count: selected.count,
                rank: Int.random(in: 0..<selected.count, using: &generator))
            let picked = selected[successorIndex]
            if retain { path.visits.append(visit) }
            source = picked.source
            try path.append(picked.step, readings: picked.readings)
            if claims.needsAnalysis { path.observe(source, readiness: readiness) }
            try control.step(.step)
        }
        if control.phase == .walking { try control.step(.reachMaximumDepth) }
        return try conclude(path, claims: claims, first: first, terminal: source, control: &control)
    }

    /// One authoritative sequence of sampled occurrences. The source rows
    /// contain references into that sequence in the order each move arrived.
    /// A repeat gets another visit, even when it closes a loop.
    private struct SamplePath<Machine: StateMachine> {
        private var ids: [Machine.Identity: Int]
        private(set) var states: [Machine.Identity]
        private var outgoing: [[Int]] = [[]]
        private let start: SampledStep<Machine>
        private struct Move {
            let action: Machine.Action
            let target: Int
            let slot: Int
            let ordinal: Int
            let receipt: TurnReceipt
        }
        private var moves: [Move] = []
        var visits: [SampledVisit<Machine>] = []

        private var observations: [Int: [Machine.Property: TemporalReadings]] = [:]
        private var sources: [Int: PendingSource<Machine>] = [:]

        /// A sampled row is partial. Keep the same visit as the first state
        /// observation, including its previously inspected but unselected arms.
        mutating func observe(_ source: PendingSource<Machine>, readiness: Bool) {
            guard source.hasOwner, readiness || source.leaf != nil else { return }
            let state = moves.last?.target ?? 0
            guard sources[state] == nil else { return }
            sources[state] = source
            source.linkedIdle?.requestIdle()
        }

        init(start: SampledStep<Machine>, readings: [Machine.Property: TemporalReadings]) {
            if !readings.isEmpty { observations[0] = readings }
            self.start = start
            states = [start.state]
            ids = [start.state: 0]
        }

        mutating func append(_ step: SampledStep<Machine>, readings: [Machine.Property: TemporalReadings]) throws {
            guard let action = step.action, let slot = step.slot, let receipt = step.receipt else {
                throw GraphEvidenceError.inconsistentArrival
            }
            let state = step.state
            if !readings.isEmpty { observations[moves.count + 1] = readings }
            let from = moves.last?.target ?? 0
            let target = ids[state] ?? states.count
            if target == states.count {
                ids[state] = target
                states.append(state)
                outgoing.append([])
            }
            outgoing[from].append(moves.count)
            moves.append(.init(action: action, target: target, slot: slot, ordinal: step.ordinal, receipt: receipt))
        }

        var trace: [SampledStep<Machine>] {
            [start] + moves.map {
                .init(action: $0.action, state: states[$0.target], slot: $0.slot, ordinal: $0.ordinal, receipt: $0.receipt)
            }
        }

        func selection(at visit: Int) -> (slot: Int, ordinal: Int)? {
            guard moves.indices.contains(visit) else { return nil }
            return (moves[visit].slot, moves[visit].ordinal)
        }

        /// A visit addresses its source before a move, or the final snapshot at the depth limit.
        func source(of visit: Int) -> Int { visit == 0 ? 0 : moves[visit - 1].target }

        func rows(fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>],
                  evidence: FairnessFacts?) -> (ClaimRows<Machine>, [Machine.Property: FiniteSafetyReceipt]) {
            // Bind sibling answers as the path receives its physical row numbers.
            var receipts: [Machine.Property: FiniteSafetyReceipt] = [:]
            func bind(_ visit: Int, state: Int, move: Int?) {
                guard let readings = observations[visit] else { return }
                for (property, arrival) in readings {
                    receipts[property, default: .init()].readings.admit(arrival, state: state, move: move)
                }
            }
            bind(0, state: 1, move: nil)
            var offsets = [0]
            var actions: [Machine.Action] = []
            var targets: [Int] = []
            var ordered: [[FairnessFacts.Progress]] = []
            actions.reserveCapacity(moves.count)
            targets.reserveCapacity(moves.count)
            for slots in outgoing {
                for slot in slots {
                    actions.append(moves[slot].action)
                    targets.append(moves[slot].target + 1)
                    bind(slot + 1, state: moves[slot].target + 1, move: targets.count)
                    if let evidence { ordered.append(evidence.selected[slot]) }
                }
                offsets.append(targets.count)
            }
            var rows = ClaimRows<Machine>(topology: .init(count: states.count, offsets: offsets, targets: targets, initial: [1]),
                snapshots: states, actions: actions, redirects: [], fairness: fairness,
                firstFairVisit: nil, visits: [:], sampledEnabledness: evidence?.enabled, sampledMoves: ordered)
            if !sources.isEmpty {
                rows.observation = { [sources] start, end in
                    sources[end]?.query(from: start == end ? nil : sources[start]).binding
                }
            }
            return (rows, receipts)
        }
    }

    private static func conclude<Machine: StateMachine>(
        _ path: SamplePath<Machine>, claims: SampleClaims<Machine>, first: Machine, terminal: PendingSource<Machine>,
        control: inout SimulationControl
    ) throws -> NativeSimulationResult<Machine> {
        let reason: SimulationStopReason = control.result == .maximumDepth ? .maximumDepth : .deadEnd
        if claims.needsAnalysis {
            let evidence = try claims.fairness.isEmpty ? nil : observeFairness(
                path, terminal: reason == .maximumDepth ? terminal : nil,
                fairness: claims.fairness, first: first)
            if SimulationControl.hasFairnessEvidence(needsFairness: !claims.fairness.isEmpty, available: evidence != nil) {
                var (rows, receipts) = path.rows(fairness: claims.fairness, evidence: evidence)
                var run = CheckerRun.forGraph()
                for (property, condition) in claims.analysis {
                    let receipt = receipts.removeValue(forKey: property) ?? .init()
                    let analysis = try rows.evaluateClaim(condition, using: &run, receipt: receipt).analysis
                    switch SimulationControl.temporalVerdict(available: analysis != nil && analysis?.status != .unavailable,
                                                              violated: analysis?.status == .violated) {
                    case .unavailable:
                        throw ExplorationError.unsupportedValidationProperty(
                            Machine.formalPropertyNames[property] ?? String(reflecting: property))
                    case .violated:
                        guard let witness = analysis?.witness else { throw GraphEvidenceError.missingWitness }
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
    private static func observeFairness<Machine: StateMachine>(
        _ path: SamplePath<Machine>, terminal: PendingSource<Machine>?,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>], first: Machine
    ) throws -> FairnessFacts? {
        var facts = FairnessFacts(enabled: Array(repeating: Array(repeating: false, count: path.states.count),
                                                 count: fairness.count))
        func observations(at sample: SampledVisit<Machine>, selected: (slot: Int, ordinal: Int)?) throws -> [Bool] {
            var visit = sample
            var enabled = Array(repeating: false, count: fairness.count)
            var progress = Array(repeating: FairnessFacts.Progress.pending, count: fairness.count)
            // Fairness observes the original order, independent of sample order.
            for (slot, action) in visit.actions.enumerated() {
                let chosen = selected.flatMap { $0.slot == slot + 1 ? $0.ordinal : nil }
                // An already enabled promise cannot demand another transition.
                // Its selected edge, if any, is judged from the saved path.
                guard let firstMatch = fairness.indices.first(where: { index in
                    guard !enabled[index] else { return false }
                    let matched = fairness[index].matches(action)
                    if chosen != nil { progress[index] = matched ? .matched : .observed(false) }
                    return matched
                }) else { continue }
                // Match each promise once for this binding. Delay the suffix
                // until a real endpoint needs it, keeping projection faults in order.
                var matches = Array(repeating: false, count: fairness.count - firstMatch - 1)
                func inspect(_ successor: Machine.Identity, _ ordinal: Int) throws -> Bool {
                    var needsAnother = false
                    for index in firstMatch..<fairness.count where !enabled[index] {
                        let condition = fairness[index]
                        if ordinal == 1 && index > firstMatch {
                            matches[index - firstMatch - 1] = condition.matches(action)
                        }
                        guard index == firstMatch || matches[index - firstMatch - 1] else {
                            if chosen != nil { progress[index] = .observed(false) }
                            continue
                        }
                        let takes = try Machine.projectedFairMove(condition, from: sample.machine.snapshot, to: successor)
                        enabled[index] = takes
                        if !takes { needsAnother = true }
                        if let chosen {
                            if ordinal == chosen { progress[index] = .observed(takes) }
                            if ordinal < chosen && takes { progress[index] = .matched }
                        }
                    }
                    // A promise for another action cannot demand a later arm of this one.
                    return needsAnother
                }
                try visit.endpoints(slot, configurationSource: first, inspect)
                if enabled.allSatisfy({ $0 }) { break }
            }
            visit.finishSampling()
            if selected != nil { facts.selected.append(progress) }
            return enabled
        }

        var recorded: Set<Int> = []
        func record(_ visit: SampledVisit<Machine>, at position: Int) throws -> Bool {
            let row = path.source(of: position)
            let values = try observations(at: visit, selected: path.selection(at: position))
            let observed = !recorded.insert(row).inserted
            for scope in fairness.indices {
                guard SimulationControl.consistentEnabledness(observed: observed, previous: facts.enabled[scope][row],
                                                              current: values[scope]) else { return false }
                facts.enabled[scope][row] = values[scope]
            }
            return true
        }
        for (index, visit) in path.visits.enumerated() {
            guard try record(visit, at: index) else { return nil }
        }
        if let terminal {
            let last = try SampledVisit(terminal)
            guard try record(last, at: path.visits.count) else { return nil }
        }
        return facts
    }
}
