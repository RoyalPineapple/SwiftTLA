import Dispatch

/// Identities SwiftTLA generates (a generated snapshot or a generated VIEW value) may use 64-bit fingerprints.
/// Caller-defined identities always compare values because Hashable permits unequal values to share a hash.
private struct SeenIdentities<Identity: Hashable> {
    private static var pageSize: Int { 16_384 }
    private let compareValues: Bool
    private var pages: [[Identity]] = []

    init(compareValues: Bool) {
        self.compareValues = compareValues
    }

    private struct Entry {
        let hash: Int
        let id: Int
    }

    /// One probe of the table: the identity's fingerprint and either its state ID or the free slot
    /// where the probe stopped. Inserting an absent identity places it in that slot without
    /// probing again, unless the table has grown or the slot was taken since.
    struct Lookup {
        let hash: Int
        let id: Int?
        fileprivate let slot: Int
        fileprivate let tableSize: Int
    }

    private var entries = Array(repeating: Entry(hash: 0, id: -1), count: 16_384)
    private(set) var count = 0

    func lookup(_ identity: Identity, hash: Int) -> Lookup {
        var slot = CandidateIndex.firstSlot(hash: hash, capacity: entries.count)
        while true {
            let entry = entries[slot]
            if !CandidateIndex.occupied(entry.id + 1) {
                return Lookup(hash: hash, id: nil, slot: slot, tableSize: entries.count)
            }
            if CandidateIndex.compares(storedHash: entry.hash, hash: hash)
                && (!compareValues || pages[entry.id / Self.pageSize][entry.id % Self.pageSize] == identity) {
                return Lookup(hash: hash, id: entry.id, slot: slot, tableSize: entries.count)
            }
            slot = CandidateIndex.nextSlot(position: slot, capacity: entries.count)
        }
    }

    /// `lookup` must be the absent result of probing for the identity.
    mutating func insert(_ identity: Identity, at lookup: Lookup) -> Int {
        let id = count
        if compareValues {
            if id % Self.pageSize == 0 {
                var page: [Identity] = []
                page.reserveCapacity(Self.pageSize)
                pages.append(page)
            }
            pages[pages.count - 1].append(identity)
        }
        count += 1
        let entry = Entry(hash: lookup.hash, id: id)
        let loadLimit = entries.count - entries.count / 4
        if CandidateIndex.exceedsLoad(candidateCount: count, limit: loadLimit) {
            grow()
            place(entry)
        } else if CandidateIndex.canReuseProbe(sameTable: lookup.tableSize == entries.count,
                                               slotOccupied: CandidateIndex.occupied(entries[lookup.slot].id + 1)) {
            entries[lookup.slot] = entry
        } else {
            place(entry)
        }
        return id
    }

    private mutating func grow() {
        let previous = entries
        entries = Array(repeating: Entry(hash: 0, id: -1), count: previous.count * 2)
        for entry in previous where CandidateIndex.occupied(entry.id + 1) { place(entry) }
    }

    private mutating func place(_ entry: Entry) {
        var slot = CandidateIndex.firstSlot(hash: entry.hash, capacity: entries.count)
        while CandidateIndex.occupied(entries[slot].id + 1) {
            slot = CandidateIndex.nextSlot(position: slot, capacity: entries.count)
        }
        entries[slot] = entry
    }
}

extension NativeStateComparison {
    /// `generatedIdentity` says the search identity is one SwiftTLA generated, whose hash covers what `==` compares.
    package static func effective(generatedIdentity: Bool, requested: NativeStateComparison?) -> NativeStateComparison {
        AdmissionPolicy.usesFingerprints(generated: generatedIdentity,
                                         word64: Int.bitWidth == 64, requestedExact: requested == .exact)
            ? .fingerprint64 : .exact
    }
}

/// TLC supplies the path incrementally. Resume the Checker only until the requested row is available.
/// As in the original run, level-dependent registers include the preceding off-path sources.
package struct ExplorationPrefix<Machine: StateMachine> {
    private let initial: Machine
    private let maximumStates: Int
    private var engine: CheckerRun
    private var source: Checker.Machine.Output
    private var seen: SeenIdentities<Machine.Snapshot>
    private var waiting: [Machine?] = []
    private var context: CheckingContext<Machine.CheckingRegisters>
    package typealias Move = (action: Machine.Action, machine: Machine, permitted: Bool)
    private var expanded: [Machine.Snapshot: [Move]] = [:]
    private var awaitingAdmission: Machine.Snapshot?
    private var freeze: FreezeTraversal?

    package init(initialMachines: [Machine], maximumStates: Int, globalFreeze: GlobalFreeze? = nil) throws {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        guard let initial = initialMachines.first else { throw ExplorationError.noInitialStates }
        self.initial = initial
        self.maximumStates = maximumStates
        freeze = try globalFreeze.map { try FreezeTraversal($0) }
        let registers = try initial.initialCheckingRegisters()
        context = CheckingContext(registers: registers, observations: nil)
        let comparison = NativeStateComparison.effective(generatedIdentity: Machine.self is any GeneratedModelMachine.Type, requested: nil)
        seen = SeenIdentities(compareValues: comparison == .exact)
        engine = try CheckerRun(configuration: .init(budget: maximumStates, goals: 0, invariants: 0,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: false, temporalClaims: 0))
        source = try engine.ask(.start)
        guard case .initialStates = source else { throw ComposedRefusal(action: "replay start") }
        for machine in initialMachines {
            guard try machine.assumptionsHold() else { throw ExplorationError.assumptionViolated }
            try discover(machine)
        }
        source = try engine.ask(.initialsDone)
    }

    /// The replay consumes raw moves before admitting them, with no selected claims.
    private mutating func discover(_ machine: Machine, permitted: Bool = true) throws {
        guard machine.hasSameConfiguration(as: initial) else { throw ExplorationError.configurationMismatch }
        var question = try engine.ask(.arrive(changed: .init(members: []), containsGoal: .init(members: []), permitted: permitted))
        var lookup: SeenIdentities<Machine.Snapshot>.Lookup?
        while true {
            switch question {
            case .checkConstraint: question = try engine.ask(.constraint(holds: machine.satisfiesStateConstraint()))
            case .lookUpIdentity:
                let snapshot = machine.snapshot
                let result = seen.lookup(snapshot, hash: snapshot.hashValue)
                lookup = result
                question = try engine.ask(.identity(seen: (result.id ?? -1) + 1, moved: false))
            case .reachability: question = try engine.ask(.observedGoals(found: .init(members: [])))
            case .invariants: question = try engine.ask(.safety(broken: .init(members: [])))
            case .probeTemporal, .temporal: question = try engine.ask(.probed)
            case .skipped, .retained: return
            case .admitted(let assigned):
                guard let lookup, assigned.number == seen.count + 1 else { throw ExplorationError.configurationMismatch }
                _ = seen.insert(machine.snapshot, at: lookup)
                waiting.append(machine)
                return
            case .finished(.stateLimit): throw ExplorationError.stateLimitExceeded(maximumStates)
            default: throw ComposedRefusal(action: "replay arrival")
            }
        }
    }

    /// An excluded move can witness a boundary violation and still counts against deadlock.
    /// Only permitted moves can put another source on the frontier.
    package mutating func successors(of snapshot: Machine.Snapshot) throws -> [Move] {
        while expanded[snapshot] == nil {
            try Task.checkCancellation()
            if let previous = awaitingAdmission {
                for successor in expanded[previous]! {
                    try discover(successor.machine, permitted: successor.permitted)
                }
                source = try engine.ask(.expanded(stoppedWithMoves: false, stoppedWithout: false))
                awaitingAdmission = nil
            }
            guard case .expand(let state) = source, let machine = waiting[state.number - 1] else {
                throw ExplorationError.traceTargetNotReachable
            }
            waiting[state.number - 1] = nil
            if context.currentLevel != engine.level { try context.advanceLevel() }
            var row: [Move] = []
            _ = try machine.visitValidationOutcomes(checking: &context, { action, next in
                row.append((action, next, true))
                return true
            }, onEvaluationFailure: { action, reason in throw MachineActionEvaluationFailure(action: action, reason: reason) })
            if Machine.hasActionConstraint {
                for index in row.indices {
                    row[index].permitted = try machine.satisfiesActionConstraint(to: row[index].machine, checking: &context)
                }
            }
            if freeze != nil {
                guard context.currentLevel < Int.max else { throw ExplorationError.levelOverflow }
                let level = context.currentLevel + 1
                row = try row.filter { try freeze?.permits(from: machine, to: $0.machine, successorLevel: level) != false }
            }
            let key = machine.snapshot
            expanded[key] = row
            awaitingAdmission = key
        }
        return expanded[snapshot]!
    }
}

/// The time spent in one section of the search that runs once or more for each edge, as an estimate.
///
/// Reading the clock around every call of such a section costs more than some sections do, so the clock is read
/// around one call in `period` (the first call and every `period`-th after it). Every call still runs its work; only
/// the reading is sampled. The total is the timed calls' mean duration times the number of calls.
private struct SampledDuration {
    static var period: Int { 64 }
    private var calls = 0
    private var timedCalls = 0
    private var timedNanoseconds: UInt64 = 0

    /// Counts one call of the section: the clock reading it starts at when this call is timed, otherwise `nil`.
    mutating func start() -> UInt64? {
        calls += 1
        return calls % Self.period == 1 ? DispatchTime.now().uptimeNanoseconds : nil
    }

    /// Ends a call that `start` began.
    mutating func finish(_ started: UInt64?) {
        guard let started else { return }
        timedCalls += 1
        timedNanoseconds += DispatchTime.now().uptimeNanoseconds - started
    }

    /// The estimated time of all calls.
    var nanoseconds: UInt64 {
        guard timedCalls > 0 else { return 0 }
        return UInt64((Double(timedNanoseconds) / Double(timedCalls) * Double(calls)).rounded())
    }
}

private struct ValidationVisitorFailure<Action: Hashable & Sendable>: Error {
    let action: Action
    let reason: any Error
}

package struct ValidationActionFailureOccurrence: Equatable, Sendable {
    package let source: Int
    package let failure: NativeAlternativeFailure
}

/// The generated machine is the execution authority for native validation.
/// This traversal retains only the seen-state index and the pending frontier;
/// callers persist evidence as events arrive.
public enum MachineValidationEvent<Machine: StateMachine>: Sendable {
    case state(id: Int, snapshot: Machine.Snapshot, initial: Bool, predecessor: Int?, action: Machine.Action?)
    case edge(source: Int, action: Machine.Action, target: Int)
    case invariantFailure(property: Machine.Property, snapshot: Machine.Snapshot, predecessor: Int?, action: Machine.Action?)
    /// A finite temporal safety finding on an arrival outside retained graph topology.
    case temporalSafetyProbeFailure(property: Machine.Property, snapshot: Machine.Snapshot, predecessor: Int?, action: Machine.Action?)
    case deadlock(state: Int)
    case reachability(property: Machine.Property, snapshot: Machine.Snapshot, predecessor: Int?, action: Machine.Action?)
    case evaluationFailure(source: Int, action: Machine.Action, reason: NativeMachineEvaluationError)
}

/// Formal identity of an observed VIEW: its evaluated value, which writes its own formal projection,
/// or the positions of the state variables it is a tuple of. Field positions use the complete
/// projection's canonical field order and the VIEW's declared tuple order.
public enum ValidationCaptureIdentity: Sendable {
    case evaluated(any _NativeFormalValue)
    case tupleFields([Int])
}

public struct MachineValidationObservation<Machine: StateMachine>: Sendable {
    public let event: MachineValidationEvent<Machine>
    public let checkingLevel: Int?
    public let identity: ValidationCaptureIdentity?

    public init(event: MachineValidationEvent<Machine>, checkingLevel: Int?, identity: ValidationCaptureIdentity?) {
        self.event = event
        self.checkingLevel = checkingLevel
        self.identity = identity
    }
}

/// Distinguishes observed complete-state edges from redirects to retained identities.
package struct ValidationIdentityEvidence: Sendable {
    package var omittedInitial = false
    /// Zero-based positions in the emitted edge stream.
    package var redirectedEdges: Set<Int> = []
    /// Two different search identities shared a fingerprint.
    package var fingerprintCollided = false

    package var omittedSnapshots: Bool { omittedInitial || !redirectedEdges.isEmpty }
}

package struct ObservedBranchEvidence: Sendable {
    package let yields: [NativeBranchYield]
    /// The visitor stopped early or some coalesced yields cannot be assigned to a destination.
    package let isPartial: Bool
}

private enum ObservedBranchDestination {
    case edge(Int)
    case violation
}

package struct ValidationBranchEvidence: Sendable {
    package var edges: [Int: ObservedBranchEvidence] = [:]
    package var decisiveArrival: ObservedBranchEvidence?

    fileprivate mutating func record(_ batches: [[NativeBranchYield]], for destinations: [ObservedBranchDestination?],
                                     delivered: Int, stoppedEarly: Bool) {
        // Generated visitors append one batch per invocation in callback order. A
        // conformance that cannot account for every callback supplies no evidence here.
        let retainedCounts = batches.map { $0.lazy.filter(\.retained).count }
        guard retainedCounts.reduce(0, +) == delivered, destinations.count <= delivered else { return }
        var index = 0
        for (batchIndex, batch) in batches.enumerated() {
            let retained = retainedCounts[batchIndex]
            let stoppedInBatch = stoppedEarly && batchIndex == batches.count - 1
            for yield in batch where yield.retained {
                guard destinations.indices.contains(index) else { return }
                defer { index += 1 }
                guard let destination = destinations[index] else { continue }
                let evidence = ObservedBranchEvidence(yields: retained == 1 ? batch : [yield],
                    isPartial: stoppedInBatch || (retained > 1 && batch.count > retained))
                switch destination {
                case .edge(let position): edges[position] = evidence
                case .violation: decisiveArrival = evidence
                }
            }
        }
    }
}

public struct MachineValidationSummary<Property: Hashable & Sendable>: Sendable {
    public enum Completion: Equatable, Sendable {
        case exhausted
        case decisiveViolation
        case decisiveReachability
        case evaluationFailure(NativeMachineEvaluationError)
    }

    public let completion: Completion
    public let searchIdentity: NativeSearchIdentity
    public let stateComparison: NativeStateComparison
    /// The first model evaluation failure, even when another checking outcome stops exploration.
    public let firstEvaluationFailure: NativeMachineEvaluationError?
    public let initialStates: Int
    public let states: Int
    public let edges: Int
    /// Highest one-based BFS level among discovered states.
    public let maximumLevel: Int
    public let violatedInvariants: Set<Property>
    public let reachedProperties: Set<Property>
    public let deadlockFound: Bool
    /// Exhausted traversal only: selected fairness scope, then emitted state ID.
    public let fairnessEnabledness: [[Bool]]?
    public let timing: MachineValidationTiming
    /// Ordered typed events only when exhaustive visits captured every failure callback.
    /// An empty sequence is a checked absence of action failures. A nil value is unavailable.
    package let orderedActionFailureHistory: [ValidationActionFailureOccurrence]?
    /// A run that retains a graph returns the first failure of a fairness query here instead of throwing it.
    package let fairnessFailure: (any Error)?
    package let identityEvidence: ValidationIdentityEvidence?
    /// A fingerprint hit omitted a different snapshot. Nil if fingerprint hits were not compared.
    public var fingerprintOmittedSnapshots: Bool? {
        stateComparison == .fingerprint64 ? identityEvidence?.fingerprintCollided : nil
    }
    package let branchEvidence: ValidationBranchEvidence?
    package let traversal: NativeTraversalCoverage?
    package let decisiveArrivalExclusion: NativeCounterexampleAdmission?
    package let checkingContextAccess: NativeCheckingContextAccess?
    /// What the search kept of the states a `@Constraint` turned away, to inspect each one once.
    package let rememberedExclusions: RememberedExclusions
}

/// An excluded state is in no seen table, so the search remembers it apart to inspect it once.
/// Exact comparison keeps whole states. Fingerprint comparison keeps 64-bit fingerprints, which can collide:
/// a collision skips one inspection, so the collision estimate counts these fingerprints too.
package struct RememberedExclusions: Equatable, Sendable {
    package let wholeStates: Int
    package let fingerprints: Int
}

/// Carries the observed prefix when a report requested traversal scope and reached its state budget.
package struct ObservedNativeStateLimit: Error {
    package let maximumStates: Int
    package let traversal: NativeTraversalCoverage
}

/// Where a check spent its time. `elapsedNanoseconds` is read exactly. The other times are estimates: a section that
/// runs for each edge is timed on one call in 64 and its total scaled to all calls, and `successorNanoseconds` is the
/// exactly read time of the successor steps less the estimated time of inspecting their edges.
public struct MachineValidationTiming: Sendable {
    public let elapsedNanoseconds: UInt64
    public let successorNanoseconds: UInt64
    public let invariantNanoseconds: UInt64
    public let reachabilityNanoseconds: UInt64
    public let constraintNanoseconds: UInt64
    public let seenLookupNanoseconds: UInt64
    public let seenHashNanoseconds: UInt64
    public let seenProbeNanoseconds: UInt64
    public let seenInsertNanoseconds: UInt64
    public let configurationNanoseconds: UInt64
    public let eventNanoseconds: UInt64
    public let successorCalls: Int
}

/// Checks generated Swift transitions without retaining a graph or invoking TLC.
/// A decisive result contains only the explored prefix; only `exhausted`
/// establishes that all states and edges were visited within the limit.
public enum MachineValidator {
    public static func run<Machine: StateMachine>(
        initialOutcomes: InitialEvaluationOutcomes<Machine>,
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try runWithIdentity(initialMachines: initialOutcomes.states,
            initialFailure: initialOutcomes.firstFailure, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in machine.snapshot },
            usesView: false, emit: { event, _, _ in try emit(event) })
    }

    public static func run<Machine: StateMachine>(
        initialMachines: [Machine],
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in machine.snapshot }, usesView: false, emit: { event, _, _ in try emit(event) })
    }

    /// The identity is a typed state function. Equal identities share one exploration node;
    /// the completed result is then a view graph, not a full-state reachability graph.
    /// Events still carry complete representative snapshots.
    public static func run<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialOutcomes: InitialEvaluationOutcomes<Machine>,
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        identity: (Machine) throws -> Identity,
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try runWithIdentity(initialMachines: initialOutcomes.states,
            initialFailure: initialOutcomes.firstFailure, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in try identity(machine) },
            usesView: true, emit: { event, _, _ in try emit(event) })
    }

    public static func run<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine],
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        identity: (Machine) throws -> Identity,
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in try identity(machine) },
            usesView: true, emit: { event, _, _ in try emit(event) })
    }

    /// The checking level is the BFS depth exposed by TLCGet("level"): initial
    /// states have level one, and a successor has its source level plus one.
    /// Only a generated machine's own VIEW search passes `_generatedView: true`: that identity's synthesized hash covers
    /// everything its `==` compares, so it may be fingerprinted. Every other identity is compared exactly.
    public static func run<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialOutcomes: InitialEvaluationOutcomes<Machine>,
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        identity: (Machine, Int) throws -> Identity,
        _generatedView generatedView: Bool = false,
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try runWithIdentity(initialMachines: initialOutcomes.states,
            initialFailure: initialOutcomes.firstFailure, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: identity,
            usesView: true, generatedView: generatedView, emit: { event, _, _ in try emit(event) })
    }

    public static func run<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine],
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        identity: (Machine, Int) throws -> Identity,
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: identity, usesView: true, emit: { event, _, _ in try emit(event) })
    }

    public static func capture<Machine: StateMachine>(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, identity: { machine, _ in machine.snapshot }, usesView: false) { event, level, _ in
            try observe(.init(event: event, checkingLevel: level, identity: nil))
        }
    }

    /// Generated scenarios project an identity for evidence only when a state event needs it.
    public static func capture<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        identity: (Machine, Int) throws -> Identity,
        _generatedView generatedView: Bool = false,
        project: (Identity) throws -> ValidationCaptureIdentity,
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, identity: identity, usesView: true, generatedView: generatedView) { event, level, value in
            try observe(.init(event: event, checkingLevel: level, identity: try value.map(project)))
        }
    }

    /// Keep concrete states in the frontier. A verified strong equivalence changes only
    /// the visited key, with the same arrival checks as an ordinary exhaustive run.
    static func linkedSearch<Machine: StateMachine>(
        _ plan: LinkedSearch, initial: [Machine], maximumStates: Int, capture: LinkedCapture<Machine>? = nil
    ) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, emit in
            var admitted = 0
            do {
                return try runWithIdentity(initialMachines: initial, initialFailure: nil, maximumStates: maximumStates,
                    checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                    fairness: fairness, identity: { machine, _ in
                        guard let snapshot = machine.snapshot as? SystemSnapshot else { throw LinkedPlanError.invalid }
                        return try plan.key(snapshot)
                    }, usesView: false, capture: capture, emit: { event, _, _ in
                        if case .state = event { admitted += 1 }
                        try emit(event)
                    })
            } catch is LinkedPlanError {
                throw LinkedProjectionFailure(admitted: admitted)
            }
        }
    }

    static func recordingSearch<Machine: StateMachine>(
        _ capture: LinkedCapture<Machine>, initial: [Machine], maximumStates: Int
    ) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, emit in
            try runWithIdentity(initialMachines: initial, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness,
                identity: { machine, _ in machine.snapshot }, usesView: false, capture: capture,
                emit: { event, _, _ in try emit(event) })
        }
    }

    /// A search that visits one state of each family of states a swap of `group` turns into each other. The state it
    /// keeps for a family is the first one it reached, so every path it reports is a run of the model.
    package static func symmetricSearch<Machine: StateMachine>(
        _ group: ValueSymmetryGroup, initial: [Machine], maximumStates: Int
    ) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, emit in
            try runWithIdentity(initialMachines: initial, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness,
                identity: { machine, _ in group.canonical(try machine.formalProjection(of: machine.snapshot)) },
                usesView: true, searchIdentity: .symmetry, emit: { event, _, _ in try emit(event) })
        }
    }

    private static func runWithIdentity<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine],
        initialFailure: NativeMachineEvaluationError? = nil,
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        identity: (Machine, Int) throws -> Identity,
        usesView: Bool,
        generatedView: Bool = false,
        searchIdentity identityKind: NativeSearchIdentity? = nil,
        capture: LinkedCapture<Machine>? = nil,
        emit: (MachineValidationEvent<Machine>, Int?, Identity?) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let retainsGraph = checking.retainsGraph
        let stopsOnEvaluationFailure = AdmissionPolicy.stopsOnEvaluationFailure(stopOnViolation: stopOnViolation, retainsGraph: retainsGraph)
        let supported = Set(Machine.invariantProperties).union(Machine.reachabilityProperties)
        if !retainsGraph, let unsupported = checking.properties.subtracting(supported)
            .map({ Machine.formalPropertyNames[$0] ?? String(reflecting: $0) }).sorted().first {
            throw ExplorationError.unsupportedValidationProperty(unsupported)
        }

        // A full snapshot of a generated machine, or a VIEW value its generated code reads, has a generated hash.
        // Any other identity is the caller's, and its hash may cover less than its `==` does.
        let generatedIdentity = Machine.self is any GeneratedModelMachine.Type && (!usesView || generatedView)
        let stateComparison = NativeStateComparison.effective(generatedIdentity: generatedIdentity,
                                                              requested: checking.stateComparison)
        let searchIdentity: NativeSearchIdentity = identityKind ?? (usesView ? .view : .fullSnapshot)
        var seen = SeenIdentities<Identity>(compareValues: stateComparison == .exact)
        var waiting: [Machine?] = []
        var released = 0
        var initialCount = 0
        var edgeCount = 0
        let comparesRepresentatives = (usesView || stateComparison == .fingerprint64)
            && (retainsGraph || checking.capturesIdentityEvidence)
        var identityEvidence: ValidationIdentityEvidence? = comparesRepresentatives ? .init() : nil
        var identityRepresentatives: [Machine.Snapshot]? = identityEvidence == nil ? nil : []
        // A VIEW merges different snapshots on purpose, so a fingerprint collision shows only as different VIEW values.
        var representativeIdentities: [Identity]? =
            identityEvidence != nil && usesView && stateComparison == .fingerprint64 ? [] : nil
        // A redirect to `id` with a different snapshot is a collision unless a VIEW value matched.
        func recordRedirect(to id: Int, identity value: Identity) {
            if let representative = representativeIdentities?[id] {
                if representative != value { identityEvidence?.fingerprintCollided = true }
            } else if stateComparison == .fingerprint64 {
                identityEvidence?.fingerprintCollided = true
            }
        }
        let recordsBranches = retainsGraph && stopOnViolation && !Machine.authoredBranchLocations.isEmpty
        var branchEvidence: ValidationBranchEvidence? = recordsBranches ? .init() : nil
        var maximumLevel = 0
        var violated: Set<Machine.Property> = []
        var reached: Set<Machine.Property> = []
        var deadlockFound = false
        var decisiveArrivalExclusion: NativeCounterexampleAdmission?
        // Fingerprint comparison already accepts 64-bit collisions, so it keeps no whole excluded state either.
        var inspectedExclusions = Set<Identity>()
        var inspectedExclusionFingerprints = Set<Int>()
        var exclusions: NativeConstraintExclusions? = checking.capturesInvocationScope ? .init() : nil
        let observesContext = retainsGraph || checking.capturesInvocationScope || checking.capturesCheckingContextAccess
        let observations = observesContext ? CheckingContextObservations() : nil
        var firstEvaluationFailure = initialFailure
        var orderedActionFailureHistory: [ValidationActionFailureOccurrence]? =
            checking.retainsOrderedActionFailureHistory && !stopOnViolation && !stopOnReachability
                && !retainsGraph && initialFailure == nil ? [] : nil
        // The time of the successor step of every source, read exactly: the clock is read twice for each source.
        var expansionNanoseconds: UInt64 = 0
        // The sections below run for each edge, so their times are sampled estimates (`SampledDuration`).
        var processingTime = SampledDuration()
        var invariantTime = SampledDuration()
        var reachabilityTime = SampledDuration()
        var constraintTime = SampledDuration()
        var actionConstraintTime = SampledDuration()
        var seenHashTime = SampledDuration()
        var seenProbeTime = SampledDuration()
        var seenInsertTime = SampledDuration()
        var configurationTime = SampledDuration()
        var eventTime = SampledDuration()
        var successorCalls = 0
        var fairnessEnabledness = fairness.map { _ in [Bool]() }
        // Completed fairness queries must not preempt a decisive safety result.
        var fairnessFailure: (any Error)?
        let reachability = Set(Machine.reachabilityProperties).intersection(checking.properties)

        func traversalCoverage() -> NativeTraversalCoverage? {
            exclusions.map { exclusions in
                .init(identity: searchIdentity, stateComparison: stateComparison, initialIdentities: initialCount,
                      distinctStates: seen.count,
                      retainedTransitions: edgeCount, maximumLevel: maximumLevel,
                      viewOmittedSnapshots: usesView ? identityEvidence?.omittedSnapshots : nil,
                      fingerprintOmittedSnapshots: stateComparison == .fingerprint64 ? identityEvidence?.fingerprintCollided : nil,
                      checkingContextAccess: observations?.observed ?? .init(), exclusions: exclusions,
                      queueCapacityRejections: Machine.wireQueueCapacity.flatMap { _ in observations?.queueCapacityRejections })
            }
        }

        func errorWithScope(_ error: ExplorationError) -> any Error {
            if case .stateLimitExceeded(let limit) = error, let traversal = traversalCoverage() {
                return ObservedNativeStateLimit(maximumStates: limit, traversal: traversal)
            }
            return error
        }

        func summary(_ completion: MachineValidationSummary<Machine.Property>.Completion)
            -> MachineValidationSummary<Machine.Property> {
            // An inspected edge's own work and an action constraint's are not the successor step's.
            let processingNanoseconds = processingTime.nanoseconds
            let successorNanoseconds = expansionNanoseconds > processingNanoseconds
                ? expansionNanoseconds - processingNanoseconds : 0
            return .init(completion: completion, searchIdentity: searchIdentity, stateComparison: stateComparison,
                  firstEvaluationFailure: firstEvaluationFailure,
                  initialStates: initialCount, states: seen.count,
                  edges: edgeCount, maximumLevel: maximumLevel, violatedInvariants: violated,
                  reachedProperties: reached, deadlockFound: deadlockFound,
                  fairnessEnabledness: completion == .exhausted ? fairnessEnabledness : nil,
                  timing: .init(
                    elapsedNanoseconds: DispatchTime.now().uptimeNanoseconds - startedAt,
                    successorNanoseconds: successorNanoseconds,
                    invariantNanoseconds: invariantTime.nanoseconds,
                    reachabilityNanoseconds: reachabilityTime.nanoseconds,
                    constraintNanoseconds: constraintTime.nanoseconds + actionConstraintTime.nanoseconds,
                    seenLookupNanoseconds: seenHashTime.nanoseconds + seenProbeTime.nanoseconds,
                    seenHashNanoseconds: seenHashTime.nanoseconds,
                    seenProbeNanoseconds: seenProbeTime.nanoseconds,
                    seenInsertNanoseconds: seenInsertTime.nanoseconds,
                    configurationNanoseconds: configurationTime.nanoseconds,
                    eventNanoseconds: eventTime.nanoseconds,
                    successorCalls: successorCalls),
                  orderedActionFailureHistory: orderedActionFailureHistory,
                  fairnessFailure: retainsGraph ? fairnessFailure : nil,
                  identityEvidence: identityEvidence, branchEvidence: branchEvidence, traversal: traversalCoverage(),
                  decisiveArrivalExclusion: decisiveArrivalExclusion, checkingContextAccess: observations?.observed,
                  rememberedExclusions: .init(wholeStates: inspectedExclusions.count,
                                              fingerprints: inspectedExclusionFingerprints.count))
        }

        func emitEvent(_ event: MachineValidationEvent<Machine>, level: Int? = nil, identity: Identity? = nil) throws {
            let started = eventTime.start()
            try emit(event, level, identity)
            eventTime.finish(started)
        }
        // While a composed model's source is expanded, its edge failures wait here: a shorter stop may replace them,
        // and then no observer hears of them.
        var heldFailures: [(event: MachineValidationEvent<Machine>, level: Int?, identity: Identity?)]?
        func releaseHeldFailures() throws {
            let held = heldFailures ?? []
            heldFailures = nil
            for failure in held { try emitEvent(failure.event, level: failure.level, identity: failure.identity) }
        }
        func reportFailure(_ event: MachineValidationEvent<Machine>, level: Int? = nil, identity: Identity? = nil) throws {
            if heldFailures != nil {
                heldFailures?.append((event, level, identity))
            } else {
                try emitEvent(event, level: level, identity: identity)
            }
        }

        guard let first = initialMachines.first else {
            if let initialFailure { return summary(.evaluationFailure(initialFailure)) }
            throw ExplorationError.noInitialStates
        }
        let freeze = try checking.globalFreeze.map { try FreezeTraversal($0, observations: observations) }
        let frozenFields = checking.globalFreeze?.fields.count ?? 0
        let shorterStops = stopOnViolation && checking.checkDeadlock && freeze == nil && Machine.self is any LinkedProvider.Type
        // Event consumers keep the selected evidence themselves. The Checker needs only whether this
        // arrival broke a claim or reached a new goal, and never needs a second copy of their graph.
        var engine = try CheckerRun(configuration: .init(budget: maximumStates, goals: 1, invariants: 1,
            usesView: usesView, frozenFields: frozenFields, shorterStops: shorterStops,
            stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, retainGraph: false, temporalClaims: 0))
        typealias Request = Checker.Machine.Output
        var next: Request?
        let initialRegisters = try first.initialCheckingRegisters()
        let arrivalRegisters = Machine._recordsArrivalCheckingRegisters ? ArrivalCheckingRegisters(initialRegisters) : nil
        var context = CheckingContext(registers: initialRegisters, observations: observations, arrivalRegisters: arrivalRegisters)
        context._linkedReplyRecorder = capture?.recordReply
        context.linkedStepRecorder = capture?.recordSystemStep

        func checkArrivalEvaluation(_ machine: Machine, atLevel level: Int) throws {
            var probe = CheckingContext(registers: arrivalRegisters?.current ?? initialRegisters, observations: nil, level: level)
            probe.startRecordingArrivalEvaluationFailure()
            try machine._checkArrivalEvaluation(checking: &probe)
        }

        func constraintHolds(_ machine: Machine, initial: Bool = false) throws -> Bool {
            let started = constraintTime.start()
            let result = try machine.satisfiesStateConstraint()
            constraintTime.finish(started)
            if !result {
                if initial { exclusions?.initialStateCandidates += 1 } else { exclusions?.successorStateCandidates += 1 }
            }
            return result
        }

        func sameConfiguration(_ machine: Machine) -> Bool {
            let started = configurationTime.start()
            let result = machine.hasSameConfiguration(as: first)
            configurationTime.finish(started)
            return result
        }

        func stateID(_ value: Identity) -> SeenIdentities<Identity>.Lookup {
            // The two counts move together, so the same calls are timed for both.
            let started = seenHashTime.start()
            let hash = value.hashValue
            seenHashTime.finish(started)
            let probeStarted = seenProbeTime.start()
            let result = seen.lookup(value, hash: hash)
            seenProbeTime.finish(probeStarted)
            return result
        }

        /// The fingerprint is the hash the seen table uses for the same identity. A search that keeps a representative
        /// per fingerprint detects every seen-table collision, so it keeps excluded states whole too: a collision here
        /// would skip an inspection with nothing to notice it.
        func firstExclusionInspection(_ identity: Identity) -> Bool {
            stateComparison == .fingerprint64 && !comparesRepresentatives
                ? inspectedExclusionFingerprints.insert(identity.hashValue).inserted
                : inspectedExclusions.insert(identity).inserted
        }

        func checkInvariants(_ machine: Machine, atLevel level: Int, predecessor: Int?, action: Machine.Action?,
                             identity: Identity? = nil, excluded: Bool = false) throws -> Bool {
            let started = invariantTime.start()
            // The configured formal check tests the action-evaluation invariant before a user invariant.
            // Inspect excluded arrivals too, because those states will never be expanded.
            // An excluded state is in no seen table, so it can arrive many times. Its actions evaluate the same way
            // each time unless checking registers travel with the arrival, so one inspection per state is enough.
            if excluded {
                let inspected = if arrivalRegisters == nil, let identity { !firstExclusionInspection(identity) } else { false }
                if AdmissionPolicy.needsExcludedEvaluation(alreadyInspected: inspected) {
                    try checkArrivalEvaluation(machine, atLevel: level)
                }
            }
            let failures = try machine.violatedInvariants(checking: checking.properties, atLevel: level)
            if AdmissionPolicy.needsFailingArrivalEvaluation(excluded: excluded, failed: !failures.isEmpty,
                                                              stopOnViolation: stopOnViolation) {
                try checkArrivalEvaluation(machine, atLevel: level)
            }
            invariantTime.finish(started)
            for property in failures {
                violated.insert(property)
                let event = MachineValidationEvent<Machine>.invariantFailure(property: property, snapshot: machine.snapshot,
                                                                            predecessor: predecessor, action: action)
                try reportFailure(event, level: level, identity: identity)
            }
            return !failures.isEmpty
        }

        let temporalProbeSelection = retainsGraph ? checking.properties : checking.boundaryTemporalProperties
        let temporalProbeConditions = try temporalProbeSelection.isEmpty ? [:] : first.temporalProperties(checking: temporalProbeSelection)
        let temporalSafetyProbes = temporalProbeConditions.compactMap { property, condition in
            let predicates = condition.safetyPredicates
            return predicates.isEmpty ? nil : (property, predicates)
        }.sorted {
            (Machine.formalPropertyNames[$0.0] ?? String(reflecting: $0.0))
                < (Machine.formalPropertyNames[$1.0] ?? String(reflecting: $1.0))
        }
        var probedTemporalFailures: Set<Machine.Property> = []
        func checkTemporalSafetyProbe(from source: Machine, to successor: Machine,
                                      predecessor: Int?, action: Machine.Action?) throws {
            for (property, predicates) in temporalSafetyProbes where !probedTemporalFailures.contains(property) {
                let failed = try predicates.contains { predicate in
                    // The stutter probe handles the arriving state, and the actual
                    // edge probe handles an implied action invariant.
                    try !predicate(successor.snapshot, successor.snapshot)
                        || (predecessor != nil && !predicate(source.snapshot, successor.snapshot))
                }
                if failed {
                    probedTemporalFailures.insert(property)
                    try reportFailure(.temporalSafetyProbeFailure(property: property, snapshot: successor.snapshot,
                        predecessor: predecessor, action: action))
                }
            }
        }

        func checkReachability(_ machine: Machine, atLevel level: Int, predecessor: Int?, action: Machine.Action?, identity: Identity? = nil) throws -> Bool {
            var found = false
            let started = reachabilityTime.start()
            let matches = try machine.matchedReachabilityProperties(checking: checking.properties)
            reachabilityTime.finish(started)
            for property in matches {
                guard reachability.contains(property) else {
                    throw ExplorationError.undeclaredReachabilityProperty(String(reflecting: property))
                }
                if reached.insert(property).inserted {
                    found = true
                } else if !retainsGraph {
                    continue
                }
                try emitEvent(.reachability(property: property, snapshot: machine.snapshot,
                                       predecessor: predecessor, action: action), level: level, identity: identity)
            }
            return found
        }

        // The visitor suspends between outcomes while the Checker reviews one arrival. An answer other
        // than admit, retain or skip hands control back to the source loop immediately.
        func review(_ candidate: Machine, from parent: Machine? = nil, predecessor: Int? = nil,
                    action: Machine.Action? = nil, level: Int, permitted: Bool = true) throws -> Bool {
            let initial = predecessor == nil
            let snapshot = candidate.snapshot
            var value: Identity?
            var lookup: SeenIdentities<Identity>.Lookup?
            var redirected = false
            var boundary: NativeCounterexampleAdmission?
            let changed: [Bool]
            let goals: [Bool]
            if let parent, let freeze {
                (changed, goals) = try freeze.observedFields(from: parent, to: candidate, successorLevel: level,
                                                           hits: engine.freezeHits)
            } else {
                changed = Array(repeating: false, count: frozenFields)
                goals = changed
            }
            var question = try engine.ask(.arrive(changed: FieldSet(members: changed), containsGoal: FieldSet(members: goals),
                                           permitted: permitted))
            if case .skipped = question {
                exclusions?.frozenCandidates += 1
                return true
            }
            if let parent, let predecessor, let action, fairnessFailure == nil {
                do {
                    for scope in fairness.indices where !fairnessEnabledness[scope][predecessor] && fairness[scope].matches(action) {
                        fairnessEnabledness[scope][predecessor] = try fairness[scope].changes?(parent.snapshot, snapshot)
                            ?? Machine._moves(from: parent.snapshot, to: snapshot)
                    }
                } catch { fairnessFailure = error }
            }
            if !permitted {
                exclusions?.actionCandidates += 1
                boundary = .excludedByActionConstraint
            }
            func retain(_ target: Int) throws {
                guard let predecessor, let action else { return }
                if redirected { identityEvidence?.redirectedEdges.insert(edgeCount) }
                edgeCount += 1
                try emitEvent(.edge(source: predecessor, action: action, target: target))
            }
            while true {
                switch question {
                case .checkConstraint:
                    let holds = try constraintHolds(candidate, initial: initial)
                    if !holds { boundary = .excludedByStateConstraint }
                    question = try engine.ask(.constraint(holds: holds))
                case .lookUpIdentity:
                    let key = try identity(candidate, level)
                    let probe = stateID(key)
                    lookup = probe
                    value = key
                    if let id = probe.id, let representative = identityRepresentatives?[id], representative != snapshot {
                        redirected = true
                        if initial { identityEvidence?.omittedInitial = true }
                        recordRedirect(to: id, identity: key)
                    }
                    question = try engine.ask(.identity(seen: (probe.id ?? -1) + 1, moved: redirected))
                case .probeTemporal, .temporal:
                    try checkTemporalSafetyProbe(from: parent ?? candidate, to: candidate, predecessor: predecessor, action: action)
                    question = try engine.ask(.probed)
                case .reachability:
                    let found = try checkReachability(candidate, atLevel: level, predecessor: predecessor, action: action, identity: value)
                    question = try engine.ask(.observedGoals(found: GoalSet(members: [found])))
                case .invariants:
                    let broken = try checkInvariants(candidate, atLevel: level, predecessor: predecessor, action: action,
                                                     identity: value, excluded: boundary != nil)
                    question = try engine.ask(.safety(broken: InvariantSet(members: [broken])))
                case .skipped: return true
                case .retained:
                    guard let target = lookup?.id else { throw ExplorationError.configurationMismatch }
                    try retain(target)
                    return true
                case .admitted(let assigned):
                    guard let lookup, let value, lookup.id == nil, assigned.number == seen.count + 1 else {
                        throw ExplorationError.configurationMismatch
                    }
                    let started = seenInsertTime.start()
                    let id = seen.insert(value, at: lookup)
                    seenInsertTime.finish(started)
                    waiting.append(candidate)
                    identityRepresentatives?.append(snapshot)
                    representativeIdentities?.append(value)
                    for scope in fairness.indices { fairnessEnabledness[scope].append(false) }
                    maximumLevel = max(maximumLevel, level)
                    if initial { initialCount += 1 }
                    try emitEvent(.state(id: id, snapshot: snapshot, initial: initial,
                                         predecessor: predecessor, action: action), level: level, identity: value)
                    try retain(id)
                    return true
                case .probeStop, .finished(.violation):
                    decisiveArrivalExclusion = boundary
                    next = question
                    return false
                case .finished:
                    next = question
                    return false
                default: throw ComposedRefusal(action: "unexpected arrival question")
                }
            }
        }

        func expand(_ source: Int, _ machine: Machine, probe: Bool) throws {
            let successorStartedAt = DispatchTime.now().uptimeNanoseconds
            defer {
                expansionNanoseconds += DispatchTime.now().uptimeNanoseconds - successorStartedAt
                successorCalls += 1
            }
            if probe {
                var moved = false
                let found = try machine.visitValidationOutcomes(checking: &context, { _, _ in
                    moved = true
                    return false
                }, onEvaluationFailure: { _, _ in
                    moved = true
                    return false
                })
                let stopped = try !moved && !found && machine._isStopped(hasSuccessor: false)
                if stopped {
                    // The summary and every observer report what the stop's trace shows, not the edge failure
                    // it replaces.
                    violated.removeAll()
                    heldFailures = nil
                    branchEvidence?.decisiveArrival = nil
                    decisiveArrivalExclusion = nil
                    deadlockFound = true
                    try emitEvent(.deadlock(state: source))
                }
                next = try engine.ask(.checkedStop(stopped: stopped))
                return
            }
            let successorLevel = context.currentLevel + 1
            capture?.begin(machine)
            if shorterStops { heldFailures = [] }
            var stateEvaluationFailed = false
            var inspectedDestinations: [ObservedBranchDestination?] = []
            var branchBatches: [[NativeBranchYield]] = []
            var delivered = 0
            var stoppedVisitor = false
            func inspect(_ action: Machine.Action, _ successor: Machine) throws -> Bool {
                capture?.record(action, successor)
                let processingStartedAt = processingTime.start()
                defer { processingTime.finish(processingStartedAt) }
                guard sameConfiguration(successor) else { throw ExplorationError.configurationMismatch }
                var permitted = true
                if Machine.hasActionConstraint {
                    let started = actionConstraintTime.start()
                    permitted = try machine.satisfiesActionConstraint(to: successor, checking: &context)
                    actionConstraintTime.finish(started)
                }
                let position = edgeCount
                let proceed = try review(successor, from: machine, predecessor: source, action: action,
                                         level: successorLevel, permitted: permitted)
                if recordsBranches {
                    switch next {
                    case .probeStop, .finished(.violation): inspectedDestinations.append(.violation)
                    default: inspectedDestinations.append(edgeCount > position ? .edge(position) : nil)
                    }
                }
                return proceed
            }
            func evaluationFailure(_ action: Machine.Action, _ reason: NativeMachineEvaluationError) throws -> Bool {
                stateEvaluationFailed = true
                if firstEvaluationFailure == nil { firstEvaluationFailure = reason }
                try emitEvent(.evaluationFailure(source: source, action: action, reason: reason))
                next = try engine.question(after: .evaluationFailed(stopNow: stopsOnEvaluationFailure))
                return next == nil
            }
            func candidates(_ visit: (Machine.Action, Machine) throws -> Bool,
                            onEvaluationFailure: (Machine.Action, NativeMachineEvaluationError) throws -> Bool) throws -> Bool {
                if let replies = checking.serviceReplies, !replies.stutters {
                    return try replies.visit(machine, checking: &context, visit, onEvaluationFailure: onEvaluationFailure)
                }
                return try machine.visitValidationOutcomes(checking: &context, visit, onEvaluationFailure: onEvaluationFailure)
            }
            func visitOutcomes(_ visit: (Machine.Action, Machine) throws -> Bool,
                               onEvaluationFailure: (Machine.Action, NativeMachineEvaluationError) throws -> Bool) throws -> Bool {
                if recordsBranches {
                    context.startRecordingBranchYields()
                    defer { branchBatches = context.finishRecordingBranchYieldBatches() }
                    return try candidates({ action, successor in
                        delivered += 1
                        let keepGoing = try visit(action, successor)
                        stoppedVisitor = stoppedVisitor || !keepGoing
                        return keepGoing
                    }, onEvaluationFailure: { action, reason in
                        let keepGoing = try onEvaluationFailure(action, reason)
                        stoppedVisitor = stoppedVisitor || !keepGoing
                        return keepGoing
                    })
                }
                guard orderedActionFailureHistory != nil else {
                    return try candidates(visit,
                        onEvaluationFailure: onEvaluationFailure)
                }
                context.startRecordingActionFailureHistory()
                var callbackReasons: [NativeMachineEvaluationError] = []
                let found = try candidates(visit,
                    onEvaluationFailure: { action, reason in
                        callbackReasons.append(reason)
                        return try onEvaluationFailure(action, reason)
                    })
                let retained = context.finishRecordingActionFailureHistory()
                if callbackReasons.elementsEqual(retained.lazy.map(\.reason)) {
                    for failure in retained {
                        orderedActionFailureHistory?.append(.init(source: source, failure: failure))
                    }
                } else {
                    orderedActionFailureHistory = nil
                }
                return found
            }
            // A constrained step finishes generation before admission reads its registers or can stop
            // on a budget or finding. Keep the ordered outcomes, including failures and coalesced yields.
            let hasSuccessor: Bool
            if Machine.hasActionConstraint {
                var row: [(Machine.Action, Result<Machine, NativeMachineEvaluationError>)] = []
                hasSuccessor = try visitOutcomes({ action, successor in
                    row.append((action, .success(successor)))
                    return true
                }, onEvaluationFailure: { action, reason in
                    row.append((action, .failure(reason)))
                    return !stopsOnEvaluationFailure
                })
                for (action, outcome) in row {
                    let proceed: Bool
                    switch outcome {
                    case .success(let successor): proceed = try inspect(action, successor)
                    case .failure(let reason): proceed = try evaluationFailure(action, reason)
                    }
                    if !proceed { break }
                }
            } else {
                do {
                    hasSuccessor = try visitOutcomes({ action, successor in
                        do { return try inspect(action, successor) } catch { throw ValidationVisitorFailure(action: action, reason: error) }
                    }, onEvaluationFailure: evaluationFailure)
                } catch let failure as ValidationVisitorFailure<Machine.Action> { throw failure.reason }
            }
            capture?.end()
            branchEvidence?.record(branchBatches, for: inspectedDestinations, delivered: delivered, stoppedEarly: stoppedVisitor)
            guard next == nil else { return }
            try releaseHeldFailures()
            let moved = freeze == nil ? hasSuccessor : engine.unfrozenMove
            let stopped = try !stateEvaluationFailed && machine._isStopped(hasSuccessor: moved)
            if stopped {
                deadlockFound = true
                try emitEvent(.deadlock(state: source))
            }
            let selected = stopped && checking.checkDeadlock
            next = try engine.ask(.expanded(stoppedWithMoves: selected, stoppedWithout: selected))
        }

        next = try engine.ask(.start)
        do {
            while let request = next {
                next = nil
                switch request {
                case .initialStates:
                    if initialFailure != nil {
                        next = try engine.question(after: .evaluationFailed(stopNow: false))
                    }
                    for machine in initialMachines {
                        guard sameConfiguration(machine) else { throw ExplorationError.configurationMismatch }
                        guard try machine.assumptionsHold() else { throw ExplorationError.assumptionViolated }
                        if try !review(machine, level: 1) { break }
                    }
                    if next == nil { next = try engine.ask(.initialsDone) }
                case .expand(let state), .probeStop(let state):
                    try Task.checkCancellation()
                    if context.currentLevel != engine.level {
                        try context.advanceLevel()
                        guard context.currentLevel < Int.max else { throw ExplorationError.levelOverflow }
                    }
                    let id = state.number - 1
                    let index = id - released
                    guard waiting.indices.contains(index), let machine = waiting[index] else {
                        throw ComposedRefusal(action: "unknown source")
                    }
                    waiting[index] = nil
                    if index >= 65_536 && index * 2 >= waiting.count {
                        waiting.removeFirst(index + 1)
                        released += index + 1
                    }
                    if case .probeStop = request { try expand(id, machine, probe: true) } else { try expand(id, machine, probe: false) }
                case .finished(let result):
                    try releaseHeldFailures()
                    switch result {
                    case .exhausted:
                        if !retainsGraph, let fairnessFailure { throw fairnessFailure }
                        return summary(.exhausted)
                    case .violation: return summary(.decisiveViolation)
                    case .reachability: return summary(.decisiveReachability)
                    case .evaluationFailure:
                        guard let firstEvaluationFailure else { throw ExplorationError.configurationMismatch }
                        return summary(.evaluationFailure(firstEvaluationFailure))
                    case .stateLimit: throw errorWithScope(.stateLimitExceeded(maximumStates))
                    case .noInitialStates: throw ExplorationError.noInitialStates
                    case .running: throw ComposedRefusal(action: "nonterminal completion")
                    }
                case .noInitialStates: throw ExplorationError.noInitialStates
                default: throw ComposedRefusal(action: "unexpected validation question")
                }
            }
            throw ComposedRefusal(action: "validation ended without a result")
        } catch {
            try releaseHeldFailures()
            throw error
        }
    }
}
