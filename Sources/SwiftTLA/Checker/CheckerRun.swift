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
/// Global freezes depend on earlier sources, including those outside the witness.
package struct ExplorationPrefix<Machine: StateMachine> {
    private let initial: Machine
    private let maximumStates: Int
    private var engine: CheckerRun
    private var source: Checker.Output
    private var seen: SeenIdentities<Machine.Identity>
    private var waiting: [PendingSource<Machine>?] = []
    private var expanded: [Machine.Identity: Bool] = [:]
    private var freeze: FreezeTraversal?

    package init(initialMachines: [Machine], maximumStates: Int, globalFreeze: GlobalFreeze? = nil) throws {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        let initial = try _FixedConfiguration.firstStart(initialMachines)
        self.initial = initial
        self.maximumStates = maximumStates
        freeze = try globalFreeze.map { try FreezeTraversal($0) }
        let comparison = NativeStateComparison.effective(generatedIdentity: Machine.self is any GeneratedModelMachine.Type, requested: nil)
        seen = SeenIdentities(compareValues: comparison == .exact)
        engine = CheckerRun(configuration: .init(budget: maximumStates, goals: 0, invariants: 0,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: false, temporalClaims: 0))
        source = try engine.ask(.start)
        guard case .initialStates = source else { throw ComposedRefusal(action: "replay start") }
        for (index, machine) in initialMachines.enumerated() {
            guard machine.hasSameConfiguration(as: initial) else { throw ExplorationError.configurationMismatch }
            try _FixedConfiguration.checkStart(machine, first: index == 0)
            let pending = PendingSource(machine)
            try discover(pending, reading: pending.query)
        }
        source = try engine.ask(.initialsDone)
    }

    /// The replay consumes raw moves before admitting them, with no selected claims.
    private mutating func discover(_ pending: PendingSource<Machine>, reading query: _AuthoredCursor.Query,
                                   permitted: Bool = true) throws {
        let machine = pending.machine
        var lookup: SeenIdentities<Machine.Identity>.Lookup?
        let outcome = try engine.review(permitted: permitted, constraint: { try machine.satisfiesStateConstraint(reading: query) },
            identity: {
                let snapshot = machine.snapshot
                let result = seen.lookup(snapshot, hash: snapshot.hashValue)
                lookup = result
                return (result.id, false)
            })
        switch outcome {
        case .skipped, .retained: return
        case .admitted(let assigned):
            guard let lookup, assigned.number == seen.count + 1 else { throw GraphEvidenceError.inconsistentArrival }
            _ = seen.insert(machine.snapshot, at: lookup)
            waiting.append(pending)
        case .finished(.stateLimit): throw ExplorationError.stateLimitExceeded(maximumStates)
        default: throw ComposedRefusal(action: "replay arrival")
        }
    }

    /// Fold trace matches while advancing the same frontier. A last raw witness needs
    /// uniqueness, but no further frontier. Deadlock needs just one unfrozen move.
    @discardableResult
    package mutating func visit(
        from snapshot: Machine.Identity, terminal: Bool, checkingDeadlock: Bool = false,
        begin: (Machine) throws -> Void,
        observe: (Machine.Action, Machine, Bool) throws -> Void
    ) throws -> Bool {
        if let result = expanded[snapshot] { return result }
        while true {
            try Task.checkCancellation()
            guard case .expand(let state) = source, let pending = waiting[state.number - 1] else {
                throw ExplorationError.traceTargetNotReachable
            }
            waiting[state.number - 1] = nil
            let machine = pending.machine
            let key = machine.snapshot
            let requested = key == snapshot
            let level = engine.level
            guard level < Int.max else { throw ExplorationError.levelOverflow }
            var moved = false
            try begin(machine)
            try pending.visit { event in
                guard case .step(let step) = event else { return true }
                let action = step.action
                let next = step.successor
                guard next.hasSameConfiguration(as: initial) else { throw ExplorationError.configurationMismatch }
                let arrival = PendingSource(next)
                let query = arrival.query(from: pending)
                let permitted = try machine.satisfiesActionConstraint(to: next, reading: query)
                if try freeze?.permits(from: machine, to: next, successorLevel: level + 1) == false { return true }
                moved = true
                if requested && checkingDeadlock { return false }
                try observe(action, next, permitted)
                if !requested || !terminal { try discover(arrival, reading: query, permitted: permitted) }
                return true
            }
            expanded[key] = moved
            if requested && terminal { return moved }
            source = try engine.ask(.expanded(stoppedWithMoves: false, stoppedWithout: false))
            if requested { return moved }
        }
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

/// The generated machine is the execution authority for native validation.
/// This traversal retains only the seen-state index and the pending frontier;
/// callers persist evidence as events arrive.
public enum MachineValidationEvent<Machine: StateMachine>: Sendable {
    case state(id: Int, snapshot: Machine.Identity, initial: Bool, predecessor: Int?, action: Machine.Action?)
    case edge(source: Int, action: Machine.Action, target: Int)
    case invariantFailure(property: Machine.Property, snapshot: Machine.Identity, predecessor: Int?, action: Machine.Action?)
    /// A finite temporal safety finding on an arrival outside retained graph topology.
    case temporalSafetyProbeFailure(property: Machine.Property, snapshot: Machine.Identity, predecessor: Int?, action: Machine.Action?)
    case deadlock(state: Int)
    case reachability(property: Machine.Property, snapshot: Machine.Identity, predecessor: Int?, action: Machine.Action?)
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
    /// The binding already captured for this retained edge, even if a later arm fails.
    package fileprivate(set) var choice: RecordedChoice?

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
    package fileprivate(set) var yields: [NativeBranchYield]
    /// The visitor stopped before finishing this arrival.
    package fileprivate(set) var isPartial: Bool
}

private enum ObservedBranchDestination {
    case edge(Int)
    case violation
}

package struct ValidationBranchEvidence: Sendable {
    package var edges: [Int: ObservedBranchEvidence] = [:]
    package var decisiveArrival: ObservedBranchEvidence?

    fileprivate mutating func record(_ yield: NativeBranchYield, at destination: ObservedBranchDestination, partial: Bool) {
        switch destination {
        case .edge(let position):
            edges[position, default: .init(yields: [], isPartial: false)].yields.append(yield)
            if partial { edges[position]?.isPartial = true }
        case .violation:
            decisiveArrival = .init(yields: [yield], isPartial: partial)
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
    public var firstEvaluationFailure: NativeMachineEvaluationError? {
        if case .evaluationFailure(let reason) = completion { return reason }
        return nil
    }
    public let initialStates: Int
    public let states: Int
    public let edges: Int
    /// Highest one-based BFS level among discovered states.
    public let maximumLevel: Int
    public let violatedInvariants: Set<Property>
    public let reachedProperties: Set<Property>
    public let deadlockFound: Bool
    /// Exhausted traversal only: selected fairness scope, then emitted state ID.
    public var fairnessEnabledness: [[Bool]]? {
        firstFairVisit?.map { $0.map { $0 > 0 } }
    }
    // Zero means exhaustion with no witness. Otherwise the source-local, one-based
    // raw visit proves the whole prefix, even if its enabling move was excluded.
    let firstFairVisit: [[Int]]?
    public let timing: MachineValidationTiming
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
    package let dependsOnLevel: Bool
    /// What the search kept of the states a `@Constraint` turned away, to inspect each one once.
    package let rememberedExclusions: RememberedExclusions
    // The summary is generic over the property alone. Only its concrete
    // producer and the matching typed request open the actor projection.
    package var runEvidence: (any Sendable)?
    /// A terminal evaluation fault publishes prior findings without a graph.
    package var partialFindings: (any Sendable)?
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
    package var partialFindings: (any Sendable)?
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

/// The engine owns its assertions, including one followed by refusal or another error.
/// Run inside the same trial the holder already uses to decide whether this turn moves.
func _checkingMove<Model: _LinkedComposable>(_ model: inout Model, _ turn: Model._Turn, _ choices: ChoiceScript) throws -> Bool
where Model._Turn == _OwnedTurn {
    // A retained run tries every turn after every reply, and nearly all refuse. A turn whose process does not stand
    // at it cannot run (`_heldTake` makes the same test first), and one whose step refuses on a copy of its own model
    // refuses here too. Refuse both without the trial copy of the whole model.
    guard model._turnIsCurrent(turn), !model._turnRefuses(turn) else { return false }
    return try _takeOwnedMove(on: &model, includeStutters: false) { trial in
        var moved = false
        try _checkingAssertions(_AuthoredAssertions(sites: [])) {
            moved = try trial._take(turn, includeStutters: true, services: nil, choices: choices, assertions: $0)
        }
        return moved
    }
}

struct ComposedRefusal: Error, CustomStringConvertible {
    let action: String
    var description: String { "the composed Checker refused \(action)" }
}

/// One run of the authored Checker. Keep its struct between replies so its graph and work tables stay in place.
/// Every reply settles before the next one.
public struct CheckerRun {
    private var held: _ModelRun<Checker>

    init(configuration: Checker.Configuration) {
        held = _ModelRun(model: Checker(
            budget: configuration.budget, goals: configuration.goals, invariants: configuration.invariants,
            usesView: configuration.usesView, frozenFields: configuration.frozenFields,
            shorterStops: configuration.shorterStops, stopOnViolation: configuration.stopOnViolation,
            stopOnReachability: configuration.stopOnReachability, retainGraph: configuration.retainGraph,
            temporalClaims: configuration.temporalClaims), schedule: _TurnOrder(guarded: false),
            // Only retained runs request a path. Streaming replies publish directly.
            fixedTurns: configuration.retainGraph ? Checker._fixedTurns : [])
    }

    /// A caller with numbered rows already has all the evidence it needs. It
    /// starts with an idle collector and sends only the judgment exchanges.
    static func forGraph() -> Self {
        Self(configuration: .init(budget: 1, goals: 0, invariants: 0, usesView: false,
            frozenFields: 0, shorterStops: false, stopOnViolation: false, stopOnReachability: false,
            retainGraph: true, temporalClaims: 0))
    }

    /// Use the same deterministic run as sendTakingOnlyOutcome. The runtime schedules all owned turns and
    /// delivers the top model's outputs in order. Only the struct is needed between inputs.
    mutating func send(_ reply: Checker.StepInput) throws -> [Checker.Output] {
        var outputs: [Checker.Output] = []
        let accepted = try held.drive(apply: { try Self.answer(reply, on: &$0, choices: $1) }, take: _checkingMove,
                       publish: { model in
            outputs += model._said
            model._said.removeAll(keepingCapacity: true)
        }, settle: { _, _ in })
        guard accepted else { throw ComposedRefusal(action: "\(reply)") }
        return outputs
    }

    var checker: Checker { held.model }
    var exploredGraph: StateGraph { checker.graph }
    var searchedAll: Bool { checker.searchedAll }
    var closedAllRows: Bool { checker.explore.exploration.outcome == .exhausted }

    private(set) var findings: Findings?
    private(set) var found = 0
    private(set) var findingPaths: [Int: Trace] = [:]
    private(set) var stops: [Int: Trace] = [:]
    private(set) var answered: (ClaimID, TemporalStatus, Trace)?
    var checkedVisit: Int { checker.visits }
    var waitingClaim: Int { max(0, checker.claim) }

    var level: Int { checker.explore.exploration.level }
    var freezeHits: [Int] { checker.explore.hits }
    var unfrozenMove: Bool { checker.explore.unfrozenMove }

    /// One settled exchange for streaming, typed rows and buffered sides. Reports are ordered, not
    /// questions. A replay may settle into another confirmation, a report and a question in one turn.
    typealias Confirmation = (_ from: Int, _ to: Int, _ slot: Int, _ startsTrace: Bool) throws -> Bool

    private static func unexpectedConfirmation(_ from: Int, _ to: Int, _ slot: Int, _: Bool) throws -> Bool {
        throw ComposedRefusal(action: "unexpected replay confirmation from \(from) to \(to) at slot \(slot)")
    }

    mutating func question(after answer: Checker.StepInput,
                           confirming confirm: Confirmation = CheckerRun.unexpectedConfirmation) throws -> Checker.Output? {
        var startsTrace = true
        var question: Checker.Output?
        var input: Checker.StepInput? = answer
        while let reply = input {
            input = nil
            for output in try send(reply) {
                switch output {
                case .found(let number):
                    guard number == found + 1 else { throw ComposedRefusal(action: "out-of-order finding") }
                    found = number
                case .findings(let report): findings = report
                case .finding(let number, let path):
                    startsTrace = true
                    findingPaths[number] = path
                case .stopped(let state, let path):
                    startsTrace = true
                    stops[state.number] = path
                case .fairness(let graph):
                    guard graph == exploredGraph else { throw GraphEvidenceError.inconsistentFairness }
                case .temporalVerdict(let claim, let status, let trace):
                    guard answered == nil else { throw ComposedRefusal(action: "unconsumed temporal result") }
                    answered = (claim, status, trace)
                case .confirm(let from, let to, let edge):
                    guard input == nil, question == nil else { throw ComposedRefusal(action: "overlapping replay") }
                    let taken = try confirm(from.number, to.number, edge, startsTrace)
                    input = .stepped(taken: taken)
                    startsTrace = false
                case .checkerBug:
                    throw ComposedRefusal(action: "checker rejected traversal evidence")
                default:
                    guard question == nil && input == nil else { throw ComposedRefusal(action: "multiple checker questions") }
                    question = output
                }
            }
        }
        return question
    }

    /// One candidate, one ordered exchange. Only ask for a fact when the owner requests it.
    /// The caller resumes its visitor, row or replay cursor once this candidate is settled.
    mutating func review(changed: [Bool] = [], containsGoal: [Bool] = [], permitted: Bool,
                         frozen: () -> Void = {}, account: () throws -> Void = {},
                         constraint: () throws -> Bool,
                         identity: () throws -> (index: Int?, moved: Bool),
                         safetyProbe: () throws -> (failed: [Int], leading: [Bool]) = { ([], []) },
                         goals: () throws -> [Bool] = { [] },
                         invariants: () throws -> [Bool] = { [] }) throws -> Checker.Output {
        var request = try ask(.arrive(changed: .init(members: changed), containsGoal: .init(members: containsGoal),
                                      permitted: permitted))
        if case .skipped = request {
            frozen()
            return request
        }
        try account()
        while true {
            switch request {
            case .checkConstraint:
                request = try ask(.constraint(holds: constraint()))
            case .lookUpIdentity:
                let answer = try identity()
                request = try ask(.identity(seen: (answer.index ?? -1) + 1, moved: answer.moved))
            case .probeTemporal, .temporal:
                let probe = try safetyProbe()
                request = try ask(probe.failed.isEmpty ? .probed :
                    .observedBoundary(failed: probe.failed, leading: .init(members: probe.leading)))
            case .reachability:
                request = try ask(.observedGoals(found: .init(members: goals())))
            case .invariants:
                request = try ask(.safety(broken: .init(members: invariants())))
            default: return request
            }
        }
    }

    mutating func takeAnswer() throws -> (ClaimID, TemporalStatus, Trace) {
        guard let answer = answered else { throw ComposedRefusal(action: "missing confirmed temporal response") }
        answered = nil
        return answer
    }

    mutating func ask(_ answer: Checker.StepInput,
                      confirming confirm: Confirmation = CheckerRun.unexpectedConfirmation) throws -> Checker.Output {
        guard let request = try question(after: answer, confirming: confirm) else {
            throw ComposedRefusal(action: "missing validation question")
        }
        return request
    }

    /// The bounded @In examples enumerate open checks. This typed call carries the
    /// actual reply. Checker and its owned callees validate its shape and phase.
    private static func answer(_ reply: Checker.StepInput, on checker: inout Checker, choices: ChoiceScript) throws -> Bool {
        func perform(on value: inout Checker) throws {
            try _checkingAssertions(_AuthoredAssertions(sites: [])) { _ = try value._performStep(reply, choices: choices, assertions: $0) }
        }
        do {
            if Checker._inputCommitsInPlace(reply) {
                try perform(on: &checker)
            } else {
                // A logged assertion may fail after the body has returned, even if
                // the assertion preceded its first write. Publish only after review.
                var trial = checker
                try perform(on: &trial)
                checker = trial
            }
        } catch is Refusal {
            return false
        }
        return true
    }
}

/// The graph is written in the order of the Checker's accepted replies. The
/// source is one based, just like the closed interval of physical edge IDs.
struct PhysicalRows: ~Copyable {
    private var initial: [Int] = []
    private var offsets = [0]
    private var targets: [Int] = []

    mutating func root(_ id: Int) throws {
        guard offsets.count == 1, targets.isEmpty, id == initial.count + 1 else {
            throw GraphEvidenceError.invalidTopology
        }
        initial.append(id)
    }

    mutating func append(from source: Int, to destination: Int, slot: Int) throws {
        guard source == offsets.count, slot == targets.count + 1, destination > 0 else {
            throw GraphEvidenceError.invalidTopology
        }
        targets.append(destination)
    }

    mutating func close(_ source: Int) throws {
        guard offsets.count == source else { throw GraphEvidenceError.invalidTopology }
        offsets.append(targets.count)
    }

    consuming func finish(count: Int, complete: Bool) throws -> StateGraph {
        guard offsets.count <= count + 1, !complete || offsets.count == count + 1 else {
            throw GraphEvidenceError.invalidTopology
        }
        // A stopped exploration can have a partially retained row and pending sources.
        offsets.append(contentsOf: repeatElement(targets.count, count: count + 1 - offsets.count))
        return StateGraph(count: count, offsets: offsets, targets: targets, initial: initial)
    }
}

/// Typed metadata in the order of the engine's original graph slots. Sparse lookup tables use
/// zero-based positions like the native identity evidence. All external slot receipts count from one.
package struct CheckedColumns<State, Move> {
    package struct Redirect {
        let actual: State
        // Kept distinct from the scan index; the arrival belonged to this source's visitor.
        let visit: Int
    }

    package var states: [State] = []
    package var moves: [Move] = []
    package var redirects: [Int: Redirect] = [:]
    // Store a source-local visit position only after a gap in its emitted move sequence.
    // Branch batches and failed evaluations remain separately typed observation evidence.
    package var visits: [Int: Int] = [:]

    // Called on admission. Retained duplicate states do not enter this column.
    package mutating func admit(_ state: State, as id: StateID) throws {
        guard id.number == states.count + 1 else { throw GraphEvidenceError.inconsistentArrival }
        states.append(state)
    }

    // Only for non-root admitted or retained replies, in the engine's exact reply order.
    // The host passes the same redirect decision it just sent to arrival.identity.
    // The returned integer is the physical edge number in the unfiltered Explore graph.
    @discardableResult
    package mutating func append(_ move: Move, actual: State, redirected: Bool,
                                 visit: Int, keptInRow: Int) throws -> Int {
        guard keptInRow > 0, visit >= keptInRow else { throw GraphEvidenceError.inconsistentArrival }
        moves.append(move)
        let slot = moves.count - 1
        if redirected {
            redirects[slot] = Redirect(actual: actual, visit: visit)
        } else if visit != keptInRow {
            visits[slot] = visit
        }
        return slot + 1
    }

    /// Read by original engine slot. A VIEW can report the representative while this receipt keeps the raw endpoint.
    package func receipt(_ edge: Int, from source: Int, to destination: Int, in graph: StateGraph) throws
        -> (move: Move, actual: State, visit: Int, redirected: Bool) {
        guard EngineGraphs.connects(edge, from: source, to: destination, in: graph),
              moves.indices.contains(edge - 1), states.indices.contains(destination - 1) else {
            throw GraphEvidenceError.invalidTopology
        }
        let redirect = redirects[edge - 1]
        let ordinal = redirect?.visit ?? visits[edge - 1] ?? (edge - graph.offsets[source - 1])
        return (moves[edge - 1], redirect?.actual ?? states[destination - 1], ordinal, redirect != nil)
    }

    package func verify(_ graph: StateGraph) throws {
        guard states.count == graph.count, moves.count == graph.targets.count,
              EngineGraphs.isGraph(NumberedGraph(count: graph.count, offsets: graph.offsets, targets: graph.targets)),
              graph.initial.allSatisfy({ $0 > 0 && $0 <= graph.count }) else {
            throw GraphEvidenceError.invalidTopology
        }
    }
}

extension CheckedColumns.Redirect: Sendable where State: Sendable {}
extension CheckedColumns: Sendable where State: Sendable, Move: Sendable {}

/// Checks generated Swift transitions without retaining a graph or invoking TLC.
/// A decisive result contains only the explored prefix; only `exhausted`
/// establishes that all states and edges were visited within the limit.
extension CheckerRun {
    public static func run<Machine: StateMachine>(
        initialMachines: [Machine],
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try CheckerRun.runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in machine.snapshot }, usesView: false,
            emit: { try emit($0.event) }).summary
    }

    /// The identity is a typed state function. Equal identities share one exploration node;
    /// the completed result is then a view graph, not a full-state reachability graph.
    /// Events still carry complete representative snapshots.
    public static func run<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine],
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>] = [],
        identity: (Machine) throws -> Identity,
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try run(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness,
                identity: { machine, _ in try identity(machine) }, emit: emit)
    }

    /// The checking level is the BFS depth exposed by TLCGet("level"): initial
    /// states have level one, and a successor has its source level plus one.
    /// Only a generated machine's own VIEW search passes `_generatedView: true`: that identity's synthesized hash covers
    /// everything its `==` compares, so it may be fingerprinted. Every other identity is compared exactly.
    public static func run<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine],
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>] = [],
        identity: (Machine, Int) throws -> Identity,
        _generatedView generatedView: Bool = false,
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try CheckerRun.runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness,
            identity: identity,
            usesView: true, generatedView: generatedView,
            emit: { try emit($0.event) }).summary
    }

}

extension CheckerRun {
    /// Keep concrete states in the frontier. A verified strong equivalence changes only
    /// the visited key, with the same arrival checks as an ordinary exhaustive run.
    static func linkedSearch<Machine: StateMachine>(
        _ plan: LinkedSearch, initial: [Machine], maximumStates: Int, capture: LinkedCapture<Machine>? = nil,
        discovery: ((LinkedSearch.Discovery) -> Void)? = nil
    ) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, retaining, observe in
            var admitted = 0
            var bound = plan
            do {
                return try CheckerRun.runWithIdentity(initialMachines: initial, maximumStates: maximumStates,
                    checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                    fairness: fairness, identity: { machine, _ -> Machine.Identity in
                        guard let snapshot = machine as? any ScheduledSystem,
                              let key = try bound.key(snapshot, limit: maximumStates, report: discovery) as? Machine.Identity else {
                            throw LinkedPlanError.invalid
                        }
                        return key
                    }, usesView: false, linkedReduction: plan.needsProjection, capture: capture, retaining: retaining, emit: { observation in
                        if case .state = observation.event { admitted += 1 }
                        try observe(observation)
                    })
            } catch is LinkedPlanError {
                throw LinkedProjectionFailure(admitted: admitted)
            }
        }
    }

    static func recordingSearch<Machine: StateMachine>(
        _ capture: LinkedCapture<Machine>, initial: [Machine], maximumStates: Int
    ) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, retaining, observe in
            try CheckerRun.runWithIdentity(initialMachines: initial, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness,
                identity: { machine, _ in machine.snapshot }, usesView: false, capture: capture, retaining: retaining,
                emit: observe)
        }
    }

    /// A search that visits one state of each family of states a swap of `group` turns into each other. The state it
    /// keeps for a family is the first one it reached, so every path it reports is a run of the model.
    static func symmetricSearch<Machine: StateMachine>(
        _ group: ValueSymmetryGroup, multipleMatches: Locked<Bool>?, initial: [Machine], maximumStates: Int
    ) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, retaining, observe in
            try CheckerRun.runWithIdentity(initialMachines: initial, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness,
                identity: { machine, _ in group.canonical(try machine.formalProjection(of: machine.snapshot)) },
                usesView: true, searchIdentity: .symmetry, multipleMatches: multipleMatches, retaining: retaining,
                emit: observe)
        }
    }

    package typealias Validation<Machine: StateMachine> = (
        summary: MachineValidationSummary<Machine.Property>, graph: CheckedGraph<Machine>?)

    package static func validate<Machine: StateMachine>(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>],
        fairnessFailure: (any Error)? = nil, retaining: Bool,
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> Validation<Machine> {
        try runWithIdentity(initialMachines: initialMachines,
            maximumStates: maximumStates, checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in machine.snapshot },
            usesView: false, retaining: retaining, fairnessFailure: fairnessFailure, emit: observe)
    }

    package static func validate<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>],
        fairnessFailure: (any Error)? = nil, retaining: Bool,
        identity: (Machine, Int) throws -> Identity, _generatedView generatedView: Bool = false,
        project: ((Identity) throws -> ValidationCaptureIdentity)? = nil,
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> Validation<Machine> {
        try runWithIdentity(initialMachines: initialMachines,
            maximumStates: maximumStates, checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: identity, usesView: true,
            generatedView: generatedView, retaining: retaining, fairnessFailure: fairnessFailure,
            project: project, emit: observe)
    }

    fileprivate static func runWithIdentity<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine],
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>],
        identity: (Machine, Int) throws -> Identity,
        usesView: Bool,
        generatedView: Bool = false,
        searchIdentity identityKind: NativeSearchIdentity? = nil,
        multipleMatches: Locked<Bool>? = nil,
        linkedReduction: Bool = false,
        capture: LinkedCapture<Machine>? = nil,
        retaining: Bool = false,
        fairnessFailure unresolved: (any Error)? = nil,
        project: ((Identity) throws -> ValidationCaptureIdentity)? = nil,
        emit: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> Validation<Machine> {
        var writer: CheckedEvidence<Machine>? = retaining ? .init() : nil
        let directory = CheckBreadcrumbs.current?.beginSearch(retaining: retaining)
        var discovery: Discovery.Writer? = retaining ? .init(maximumStates: maximumStates, directory: directory) : nil
        return try search(initialMachines: initialMachines, request: (checking, maximumStates, capture, multipleMatches),
            stopping: (stopOnViolation, stopOnReachability), scope: (fairness, unresolved),
            identity: identity,
            projection: (usesView, generatedView, identityKind, linkedReduction),
            evidence: &writer, discovery: &discovery) { event, level, key, choice in
            var observation = MachineValidationObservation(event: event, checkingLevel: level,
                identity: try key.flatMap { try project?($0) })
            observation.choice = choice
            try emit(observation)
        }
    }

    /// Synchronous visitors borrow the retained run's writer. No observer receives it.
    private static func search<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine],
        request: (checks: ModelChecks<Machine.Property>, maximumStates: Int, capture: LinkedCapture<Machine>?,
                  multipleMatches: Locked<Bool>?),
        stopping: (violation: Bool, reachability: Bool),
        scope: (fairness: [MachineFairnessCondition<Machine.Identity, Machine.Action>], failure: (any Error)?),
        identity: (Machine, Int) throws -> Identity,
        projection: (usesView: Bool, generatedView: Bool, kind: NativeSearchIdentity?, linkedReduction: Bool),
        evidence: inout CheckedEvidence<Machine>?,
        discovery: inout Discovery.Writer?,
        emit: (MachineValidationEvent<Machine>, Int?, Identity?, RecordedChoice?) throws -> Void
    ) throws -> Validation<Machine> {
        let (checking, maximumStates, capture, multipleMatches) = request
        let (stopOnViolation, stopOnReachability) = stopping
        let (fairness, fairnessFailure) = scope
        let (usesView, generatedView, identityKind, linkedReduction) = projection
        let retaining = evidence != nil
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let retainsGraph = checking.retainsGraph || retaining
        let goalOrder = Machine.reachabilityProperties.filter(checking.properties.contains)
        let reachability = Set(goalOrder)
        let invariantOrder = Machine.invariantProperties.filter(checking.properties.contains)
        let nonSafety = checking.properties.subtracting(reachability).subtracting(invariantOrder)
        let temporalProbeSelection = retainsGraph ? nonSafety.subtracting(Machine.refinementProperties) : []

        // A full snapshot of a generated machine, or a VIEW value its generated code reads, has a generated hash.
        // Any other identity is the caller's, and its hash may cover less than its `==` does.
        let generatedIdentity = Machine.self is any GeneratedModelMachine.Type && (!usesView || generatedView)
        let stateComparison = NativeStateComparison.effective(generatedIdentity: generatedIdentity,
                                                              requested: checking.stateComparison)
        let searchIdentity: NativeSearchIdentity = identityKind ?? (usesView ? .view : .fullSnapshot)
        var seen = SeenIdentities<Identity>(compareValues: stateComparison == .exact)
        var waiting: [PendingSource<Machine>?] = []
        var released = 0
        var initialCount = 0
        var edgeCount = 0
        // A linked quotient can merge different concrete arrivals even when nobody
        // records a reduction for a parent. Capture must never affect slot identity.
        let comparesRepresentatives = (usesView || stateComparison == .fingerprint64 || linkedReduction)
            && (retainsGraph || checking.capturesIdentityEvidence)
        var identityEvidence: ValidationIdentityEvidence? = comparesRepresentatives ? .init() : nil
        var identityRepresentatives: [Machine.Identity]? = identityEvidence == nil || retaining ? nil : []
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
        var dependsOnLevel = false
        var queueCapacityRejections = 0
        var firstEvaluationFailure: NativeMachineEvaluationError?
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
        var firstFairVisit = fairness.map { _ in [Int]() }

        func traversalCoverage() -> NativeTraversalCoverage? {
            exclusions.map { exclusions in
                .init(identity: searchIdentity, stateComparison: stateComparison, initialIdentities: initialCount,
                      distinctStates: seen.count,
                      retainedTransitions: edgeCount, maximumLevel: maximumLevel,
                      viewOmittedSnapshots: usesView ? identityEvidence?.omittedSnapshots : nil,
                      fingerprintOmittedSnapshots: stateComparison == .fingerprint64 ? identityEvidence?.fingerprintCollided : nil,
                      dependsOnLevel: dependsOnLevel, exclusions: exclusions,
                      queueCapacityRejections: Machine.wireQueueCapacity.map { _ in queueCapacityRejections })
            }
        }

        var runs = checking.collectRuns ? RunEvidence<Machine>(retaining: retaining && checking.globalFreeze == nil) : nil

        func summary(_ completion: MachineValidationSummary<Machine.Property>.Completion)
            -> MachineValidationSummary<Machine.Property> {
            // An inspected edge's own work and an action constraint's are not the successor step's.
            let processingNanoseconds = processingTime.nanoseconds
            let successorNanoseconds = expansionNanoseconds > processingNanoseconds
                ? expansionNanoseconds - processingNanoseconds : 0
            return .init(completion: completion, searchIdentity: searchIdentity, stateComparison: stateComparison,
                  initialStates: initialCount, states: seen.count,
                  edges: edgeCount, maximumLevel: maximumLevel, violatedInvariants: violated,
                  reachedProperties: reached, deadlockFound: deadlockFound,
                  firstFairVisit: completion == .exhausted ? firstFairVisit : nil,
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
                  fairnessFailure: retainsGraph ? fairnessFailure : nil,
                  identityEvidence: identityEvidence, branchEvidence: branchEvidence, traversal: traversalCoverage(),
                  decisiveArrivalExclusion: decisiveArrivalExclusion, dependsOnLevel: dependsOnLevel,
                  rememberedExclusions: .init(wholeStates: inspectedExclusions.count,
                                              fingerprints: inspectedExclusionFingerprints.count), runEvidence: runs)
        }

        func emitEvent(_ event: MachineValidationEvent<Machine>, level: Int? = nil, identity: Identity? = nil,
                       choice: RecordedChoice? = nil) throws {
            let started = eventTime.start()
            try emit(event, level, identity, choice)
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

        let first = try _FixedConfiguration.firstStart(initialMachines)
        let freeze = try checking.globalFreeze.map { try FreezeTraversal($0) }
        let frozenFields = checking.globalFreeze?.fields.count ?? 0
        let shorterStops = stopOnViolation && checking.checkDeadlock && freeze == nil && Machine.self is any LinkedProvider.Type
        let breadcrumbs = CheckBreadcrumbs.current
        breadcrumbs?.site("binding temporal claims")
        if let breadcrumbs {
            breadcrumbs.fairness(fairness.map { CheckReport<Machine>.FairnessScope($0).reportDescription })
        }
        // A conditional belongs to the judge and cannot create an early finite counterexample.
        let bindings: [Machine.Property: FiniteSafety<Machine.Identity>] = try temporalProbeSelection.isEmpty
            ? [:] : first._temporalBindings(checking: temporalProbeSelection).mapValues { FiniteSafety(bound: $0.condition, ids: $0.ids) }
        let required = retainsGraph ? temporalProbeSelection : nonSafety
        if let unsupported = required.subtracting(bindings.keys)
            .map({ Machine.formalPropertyNames[$0] ?? String(reflecting: $0) }).sorted().first {
            throw ExplorationError.unsupportedValidationProperty(unsupported)
        }
        let declarationOrder = bindings.keys.sorted {
            (Machine.formalPropertyNames[$0] ?? String(reflecting: $0)) <
                (Machine.formalPropertyNames[$1] ?? String(reflecting: $1))
        }
        let claims: [Machine.Property] = retaining ? declarationOrder : []
        let retainEnabledness = retaining && PendingSource<Machine>.readsBindings && bindings.values.contains { !$0.entirelyFinite }
        // A standalone leaf has no enclosing room guard and no holder roster.
        let retainReadiness = retainEnabledness && Machine.self is any ScheduledSystem.Type
            && bindings.values.contains { $0.remaining?.predicates.contains(where: \.needsReadiness) == true }
        evidence?.claims = claims
        evidence?.conditions = bindings
        let ordered = declarationOrder.filter { bindings[$0]?.predicates.isEmpty == false }
        // A fair sibling preceding a failure must be judged before selecting its witness.
        let decisive = stopOnViolation && retaining ? Set(ordered.filter { property in
            (bindings[property]?.leadingCount ?? 0) > 0
        }) : []
        var engine = CheckerRun(configuration: .init(budget: maximumStates, goals: goalOrder.count,
            invariants: invariantOrder.count + (decisive.isEmpty ? 0 : 1), usesView: usesView,
            frozenFields: frozenFields, shorterStops: shorterStops,
            stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            retainGraph: retaining, temporalClaims: claims.count))
        typealias Request = Checker.Output
        var next: Request?
        var visit = 0
        var actionVisits: [Machine.Action: Int] = [:]
        var retainedInRow = 0
        func errorWithScope(_ error: ExplorationError) throws -> any Error {
            if case .stateLimitExceeded(let limit) = error, let traversal = traversalCoverage() {
                return try ObservedNativeStateLimit(maximumStates: limit, traversal: traversal,
                    partialFindings: finishEvidence()?.partialFindings())
            }
            return error
        }

        func finishEvidence(sharingActorRows: Bool = false) throws -> CheckedGraph<Machine>? {
            guard let writer = evidence.take() else { return nil }
            let question: ClaimID? = if case .temporalClaim(let claim)? = next { claim } else { nil }
            guard let records = discovery.take() else { throw GraphEvidenceError.mismatchedDiscovery }
            return try writer.finish(engine, discovery: records.finish(), redirects: identityEvidence?.redirectedEdges ?? [],
                                     question: question, sharingActorRows: sharingActorRows)
        }

        func settle(_ completion: MachineValidationSummary<Machine.Property>.Completion) throws -> Validation<Machine> {
            breadcrumbs?.site("finishing exploration")
            let graph = try finishEvidence(sharingActorRows: runs?.collecting == true && completion == .exhausted)
            if let rows = graph?.actorRows { try runs?.attach(rows) }
            return (summary(completion), graph)
        }
        func constraintHolds(_ pending: PendingSource<Machine>, initial: Bool, predecessor: Int?,
                             reading query: _AuthoredCursor.Query) throws -> Bool {
            let started = constraintTime.start()
            breadcrumbs?.site("the state constraint")
            if let predecessor { breadcrumbs?.source(predecessor) }
            let result = try pending.machine.satisfiesStateConstraint(reading: query)
            constraintTime.finish(started)
            runs?.checked(pending, holds: result, initial: initial)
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

        func checkInvariants(_ pending: PendingSource<Machine>, atLevel level: Int, predecessor: Int?, action: Machine.Action?,
                             identity: Identity?, excluded: Bool, expandingSource: Bool,
                             reading query: _AuthoredCursor.Query) throws -> [Bool] {
            let machine = pending.machine
            let started = invariantTime.start()
            // The configured formal check tests the action-evaluation invariant before a user invariant.
            // The producer suspended on a self-edge owns the remaining bindings.
            // Restarting it here could run a later fault before this arrival is decided.
            if excluded && !expandingSource {
                let inspected = if let identity { !firstExclusionInspection(identity) } else { false }
                if AdmissionPolicy.needsExcludedEvaluation(alreadyInspected: inspected) {
                    breadcrumbs?.site("the actions of an excluded arrival")
                    try pending.inspectArrival()
                }
            }
            guard !invariantOrder.isEmpty else {
                invariantTime.finish(started)
                return []
            }
            breadcrumbs?.site("the invariants of an arrival")
            if let predecessor { breadcrumbs?.source(predecessor) }
            if Machine.readsCheckingLevel { dependsOnLevel = true }
            let failures = try machine.violatedInvariants(checking: checking.properties, atLevel: level, reading: query)
            if AdmissionPolicy.needsFailingArrivalEvaluation(excluded: excluded, failed: !failures.isEmpty,
                                                              stopOnViolation: stopOnViolation) {
                breadcrumbs?.site("the actions of a failing arrival")
                if let predecessor { breadcrumbs?.source(predecessor) }
                try pending.inspectArrival()
            }
            invariantTime.finish(started)
            for property in failures {
                violated.insert(property)
                let event = MachineValidationEvent<Machine>.invariantFailure(property: property, snapshot: machine.snapshot,
                                                                            predecessor: predecessor, action: action)
                evidence?.record(event)
                try reportFailure(event, level: level, identity: identity)
            }
            return invariantOrder.map(failures.contains)
        }

        var reported: Set<Machine.Property> = []
        @discardableResult
        func observeSafety(from source: Machine?, to target: Machine,
                           predecessor: Int?, action: Machine.Action?, level: Int, boundary: Bool,
                           deciding: Bool = false, reading query: _AuthoredCursor.Query) throws -> Bool {
            guard !ordered.isEmpty else { return false }
            for property in ordered {
                guard let binding = bindings[property] else { throw GraphEvidenceError.incompleteObservation }
                if !retaining && reported.contains(property) { continue }
                breadcrumbs?.temporal(property, at: predecessor)
                let failure = try binding.firstFailure(from: source?.snapshot, to: target.snapshot, reading: query) {
                    evidence?.retainSiblings($0, of: property)
                }
                guard let failure else { continue }
                evidence?.reject(property, leaf: failure.leaf, move: failure.move, level: level)
                let leading = failure.leaf < binding.leadingCount
                let broken = deciding && leading && decisive.contains(property)
                if leading {
                    evidence?.observePrefix(property, leaf: failure.leaf, snapshot: target.snapshot,
                                            predecessor: predecessor, action: action)
                }
                // Publication is once per property. The checker selects the concrete
                // witness after receiving the full boundary observation.
                guard broken || (boundary && reported.insert(property).inserted) else { continue }
                let finding = MachineValidationEvent<Machine>.temporalSafetyProbeFailure(
                    property: property, snapshot: target.snapshot, predecessor: predecessor, action: action)
                if broken { evidence?.record(finding) }
                try reportFailure(finding)
                if broken { return true }
            }
            return false
        }

        func checkReachability(_ machine: Machine, atLevel level: Int, predecessor: Int?, action: Machine.Action?,
                               identity: Identity?, reading query: _AuthoredCursor.Query) throws -> [Bool] {
            guard !goalOrder.isEmpty else { return [] }
            let started = reachabilityTime.start()
            breadcrumbs?.site("the reachability claims of an arrival")
            if let predecessor { breadcrumbs?.source(predecessor) }
            let matches = try machine.matchedReachabilityProperties(checking: checking.properties, reading: query)
            reachabilityTime.finish(started)
            for property in matches {
                guard reachability.contains(property) else {
                    throw ExplorationError.undeclaredReachabilityProperty(String(reflecting: property))
                }
                if !reached.insert(property).inserted && !checking.retainsGraph {
                    continue
                }
                let goal = MachineValidationEvent<Machine>.reachability(property: property, snapshot: machine.snapshot,
                    predecessor: predecessor, action: action)
                evidence?.record(goal)
                try emitEvent(goal, level: level, identity: identity)
            }
            return goalOrder.map(matches.contains)
        }

        // The visitor suspends between outcomes while the Checker reviews one arrival. An answer other
        // than admit, retain or skip hands control back to the source loop immediately.
        func review(_ pending: PendingSource<Machine>, reading query: _AuthoredCursor.Query, from parent: Machine? = nil,
                    predecessor: Int? = nil, action: Machine.Action? = nil, level: Int, permitted: Bool = true,
                    binding: (receipt: TurnReceipt?, choice: RecordedChoice?)? = nil) throws -> Bool {
            let candidate = pending.machine
            let initial = predecessor == nil
            evidence?.beginArrival(visit, host: engine.checkedVisit + 1, receipt: binding?.receipt)
            var observedSafety = false
            var capturedGoals: [Bool]?
            var capturedInvariants: [Bool]?
            let snapshot = candidate.snapshot
            var value: Identity?
            var lookup: SeenIdentities<Identity>.Lookup?
            var redirected = false
            var boundary: NativeCounterexampleAdmission?
            let changed: [Bool]
            let goals: [Bool]
            if let parent, let freeze {
                dependsOnLevel = true
                (changed, goals) = try freeze.observedFields(from: parent, to: candidate, successorLevel: level,
                                                           hits: engine.freezeHits)
            } else {
                changed = Array(repeating: false, count: frozenFields)
                goals = changed
            }
            func retain(_ target: Int, discovered: Bool = false) throws {
                guard let predecessor, let action else { return }
                if redirected { identityEvidence?.redirectedEdges.insert(edgeCount) }
                retainedInRow += 1
                try evidence?.retain(action, snapshot: snapshot, redirected: redirected, local: retainedInRow,
                                     source: predecessor, target: target, ordinal: actionVisits[action] ?? 1,
                                     choice: binding?.choice)
                if discovered {
                    try evidence?.discovered(target, recording: &discovery, from: predecessor,
                                             on: parent ?? candidate, action: action, choice: binding?.choice)
                }
                edgeCount += 1
                runs?.retained(edgeCount, redirect: redirected ? pending : nil)
                try emitEvent(.edge(source: predecessor, action: action, target: target), choice: binding?.choice)
            }
            let question = try engine.review(changed: changed, containsGoal: goals, permitted: permitted, frozen: {
                exclusions?.frozenCandidates += 1
            }, account: {
                if let parent, let predecessor, let action, fairnessFailure == nil {
                    // Unavailable declarations are a coverage fact. A fault at a required
                    // predicate is terminal here, before admission or a later binding.
                    for scope in fairness.indices where firstFairVisit[scope][predecessor] == 0 {
                        if let breadcrumbs {
                            breadcrumbs.site("checking fairness of " + fairness[scope].name)
                            breadcrumbs.source(predecessor)
                        }
                        if try Machine.takesFairMove(fairness[scope], action: action, from: parent.snapshot, to: snapshot) {
                            firstFairVisit[scope][predecessor] = visit
                        }
                    }
                }
                if !permitted {
                    exclusions?.actionCandidates += 1
                    boundary = .excludedByActionConstraint
                }
            }, constraint: {
                let holds = try constraintHolds(pending, initial: initial, predecessor: predecessor, reading: query)
                if !holds { boundary = .excludedByStateConstraint }
                return holds
            }, identity: {
                let key = try identity(candidate, level)
                let probe = stateID(key)
                lookup = probe
                value = key
                if let id = probe.id, comparesRepresentatives,
                   let representative = evidence?.representative(id) ?? identityRepresentatives?[id],
                   representative != snapshot {
                    redirected = true
                    if initial { identityEvidence?.omittedInitial = true }
                    recordRedirect(to: id, identity: key)
                }
                return (probe.id, redirected)
            }, safetyProbe: {
                observedSafety = true
                try observeSafety(from: parent, to: candidate, predecessor: predecessor, action: action,
                                  level: level, boundary: true, deciding: !initial, reading: query)
                let failures = claims.map { evidence?.rejectedLeaf($0) }
                let leading = zip(claims, failures).map { claim, leaf in
                    guard let leaf, let binding = bindings[claim] else { return false }
                    return leaf < binding.leadingCount
                }
                return (failures.map { $0.map { $0 + 1 } ?? 0 }, leading)
            }, goals: {
                let matches = try checkReachability(candidate, atLevel: level, predecessor: predecessor,
                                                    action: action, identity: value, reading: query)
                if capture != nil { capturedGoals = matches }
                return matches
            }, invariants: {
                // An exact repeat already passed its state predicates. Its physical
                // incoming transition is still a new occurrence.
                let repeated = !initial && !redirected && lookup?.id != nil
                var broken = repeated ? Array(repeating: false, count: invariantOrder.count)
                    : try checkInvariants(pending, atLevel: level, predecessor: predecessor, action: action,
                                          identity: value, excluded: boundary != nil,
                                          expandingSource: boundary != nil && parent?.snapshot == snapshot, reading: query)
                if capture != nil { capturedInvariants = broken }
                // An arrival owes its finite observations before Explore can charge
                // the state limit. Exclusions and VIEW aliases have their own probe.
                var failed = false
                if retaining && boundary == nil && !redirected && (!stopOnViolation || !broken.contains(true)) {
                    observedSafety = true
                    failed = try observeSafety(from: parent, to: candidate, predecessor: predecessor, action: action,
                                               level: level, boundary: false, deciding: true, reading: query)
                }
                if !decisive.isEmpty { broken.append(failed) }
                return broken
            })
            if boundary != nil || redirected {
                try evidence?.bindBoundary(engine.checker.boundaries, snapshot: snapshot, predecessor: predecessor, action: action)
            }
            // The engine probes exclusions and redirects during review. Bind every
            // remaining retained occurrence before assigning its state or edge slot.
            if retaining && !observedSafety && !redirected {
                switch question {
                case .admitted, .retained:
                    try observeSafety(from: parent, to: candidate, predecessor: predecessor, action: action,
                                      level: level, boundary: false, reading: query)
                default: break
                }
            }
            switch question {
            case .skipped: return true
            case .retained(let assigned):
                guard let target = lookup?.id, target + 1 == assigned.number else { throw GraphEvidenceError.inconsistentArrival }
                try retain(target)
                return true
            case .admitted(let assigned):
                guard let lookup, let value, lookup.id == nil, assigned.number == seen.count + 1 else {
                    throw GraphEvidenceError.inconsistentArrival
                }
                let started = seenInsertTime.start()
                let id = seen.insert(value, at: lookup)
                seenInsertTime.finish(started)
                try evidence?.admit(snapshot, id: id, predecessor: predecessor)
                try runs?.admitted(candidate, as: id, initial: initial)
                capture?.admitted(id, invariants: invariantOrder, broken: capturedInvariants,
                                  goals: goalOrder, found: capturedGoals)
                waiting.append(pending)
                identityRepresentatives?.append(snapshot)
                representativeIdentities?.append(value)
                for scope in fairness.indices { firstFairVisit[scope].append(0) }
                maximumLevel = max(maximumLevel, level)
                if initial {
                    try evidence?.discovered(id, recording: &discovery, from: nil, on: candidate, action: nil)
                    initialCount += 1
                }
                try emitEvent(.state(id: id, snapshot: snapshot, initial: initial,
                                     predecessor: predecessor, action: action), level: level, identity: value)
                try retain(id, discovered: true)
                return true
            case .probeStop, .finished(.violation):
                decisiveArrivalExclusion = boundary
                next = question
                return false
            case .topology, .verdict, .finished:
                next = question
                return false
            default: throw ComposedRefusal(action: "unexpected arrival question")
            }
        }

        func candidates(at source: Int, of pending: PendingSource<Machine>,
                        _ accept: (MachineStep<Machine>) throws -> (Bool, Bool?)) throws -> Bool {
            var found = false
            var consumerFailed = false
            func deliver(_ outcome: MachineOutcome<Machine>) throws -> (Bool, Bool?) {
                switch outcome {
                case .attempt(let action):
                    breadcrumbs?.action(action, at: source)
                    capture?.offered(action)
                case .capacityRejected(let action):
                    capture?.offered(action)
                    queueCapacityRejections += 1
                case .step(let step):
                    found = true
                    do { return try accept(step) } catch {
                        consumerFailed = true
                        throw error
                    }
                }
                return (true, nil)
            }
            let vertex = runs?.begin(pending.machine, at: source)
            var stopped = false
            do {
                try pending.visit { outcome in
                    let (proceed, permission) = try deliver(outcome)
                    if let vertex { runs?.observe(outcome, at: vertex, from: pending.machine, permitted: permission) }
                    stopped = !proceed
                    return proceed
                }
                if let vertex, !stopped { runs?.close(vertex) }
            } catch let failure as MachineActionEvaluationFailure<Machine.Action> where !consumerFailed {
                try evaluationFailure(at: source, failure.action, failure.reason)
            }
            return found
        }

        func evaluationFailure(at source: Int, _ action: Machine.Action, _ reason: NativeMachineEvaluationError) throws {
            visit += 1
            firstEvaluationFailure = reason
            let failure = MachineValidationEvent<Machine>.evaluationFailure(source: source, action: action, reason: reason)
            evidence?.record(failure)
            try releaseHeldFailures()
            try emitEvent(failure)
            next = try engine.question(after: .evaluationFailed)
            guard next != nil else { throw ComposedRefusal(action: "missing evaluation failure response") }
        }

        func expand(_ source: Int, _ pending: PendingSource<Machine>, probe: Bool) throws {
            let machine = pending.machine
            let successorStartedAt = DispatchTime.now().uptimeNanoseconds
            defer {
                expansionNanoseconds += DispatchTime.now().uptimeNanoseconds - successorStartedAt
                successorCalls += 1
            }

            if probe {
                let found = try candidates(at: source, of: pending) { _ in (false, nil) }
                guard next == nil else { return }
                let stopped = try !found && machine._isStopped(hasSuccessor: false)
                if stopped {
                    // The summary and every observer report what the stop's trace shows, not the edge failure
                    // it replaces.
                    violated.removeAll()
                    heldFailures = nil
                    branchEvidence?.decisiveArrival = nil
                    decisiveArrivalExclusion = nil
                    deadlockFound = true
                    evidence?.record(.deadlock(state: source))
                    try emitEvent(.deadlock(state: source))
                }
                next = try engine.ask(.checkedStop(stopped: stopped))
                return
            }
            let successorLevel = engine.level + 1
            visit = 0
            actionVisits.removeAll(keepingCapacity: true)
            retainedInRow = 0
            capture?.begin(pending, at: source)
            if shorterStops { heldFailures = [] }
            let hasSuccessor = try candidates(at: source, of: pending) { step in
                let action = step.action
                let successor = step.successor
                visit += 1
                let binding = retaining ? step.recordedBinding() : nil
                if retaining { actionVisits[action, default: 0] += 1 }
                capture?.record(step)
                let processingStartedAt = processingTime.start()
                defer { processingTime.finish(processingStartedAt) }
                guard sameConfiguration(successor) else { throw ExplorationError.configurationMismatch }
                let arrival = PendingSource(successor, observingIdle: retainReadiness, multipleMatches: multipleMatches)
                let query = arrival.query(from: pending)
                var permitted = true
                if Machine.hasActionConstraint {
                    let started = actionConstraintTime.start()
                    if let breadcrumbs {
                        breadcrumbs.site("the action constraint on a step of " + _reportValue(action))
                        breadcrumbs.source(source)
                    }
                    permitted = try machine.satisfiesActionConstraint(to: successor, reading: query)
                    actionConstraintTime.finish(started)
                }
                let position = edgeCount
                // A step can yield several times. Once admission returns, generation belongs to this input again.
                defer {
                    breadcrumbs?.action(action, at: source)
                }
                let proceed = try review(arrival, reading: query, from: machine, predecessor: source, action: action,
                                         level: successorLevel, permitted: permitted, binding: binding)
                if retainEnabledness && proceed && position == edgeCount {
                    evidence?.omittedBindings[source, default: []].insert(action)
                }
                if recordsBranches {
                    let destination: ObservedBranchDestination?
                    switch next {
                    case .probeStop, .finished(.violation): destination = .violation
                    default: destination = edgeCount > position ? .edge(position) : nil
                    }
                    if let destination, let yield = step.branch {
                        branchEvidence?.record(yield, at: destination, partial: !proceed)
                    }
                }
                return (proceed, permitted)
            }
            guard next == nil else { return }
            capture?.end(pending)
            if retainReadiness {
                guard let idle = pending.completedIdle else { throw GraphEvidenceError.incompleteObservation }
                evidence?.readiness.append(idle)
            }
            try releaseHeldFailures()
            let moved = freeze == nil ? hasSuccessor : engine.unfrozenMove
            let stopped = try machine._isStopped(hasSuccessor: moved)
            if stopped {
                deadlockFound = true
                evidence?.record(.deadlock(state: source))
                try emitEvent(.deadlock(state: source))
            }
            let selected = stopped && checking.checkDeadlock
            next = try engine.ask(.expanded(stoppedWithMoves: selected, stoppedWithout: selected))
            try evidence?.close(source + 1)
        }

        if !claims.isEmpty {
            let finite = claims.map { !(bindings[$0]?.predicates.isEmpty ?? true) }
            let moves = claims.map(decisive.contains)
            guard try engine.send(.scopes(finite: .init(members: finite), moves: .init(members: moves))).isEmpty else {
                throw ComposedRefusal(action: "unexpected reply to scopes")
            }
        }
        func drive() throws -> Validation<Machine> {
            do {
                let question = try Self.collect(initialMachines, ask: { try engine.ask($0) }, initial: { machine in
                    visit += 1
                    breadcrumbs?.site("checking the initial states")
                    guard sameConfiguration(machine) else { throw ExplorationError.configurationMismatch }
                    try _FixedConfiguration.checkStart(machine, first: visit == 1)
                    let pending = PendingSource(machine, observingIdle: retainReadiness, multipleMatches: multipleMatches)
                    _ = try review(pending, reading: pending.query, level: 1)
                    defer { next = nil }
                    return next
                }, expand: { id, probe in
                    guard engine.level < Int.max else { throw ExplorationError.levelOverflow }
                    let index = id - released
                    guard waiting.indices.contains(index), let pending = waiting[index] else {
                        throw ComposedRefusal(action: "unknown source")
                    }
                    waiting[index] = nil
                    if index >= 65_536 && index * 2 >= waiting.count {
                        waiting.removeFirst(index + 1)
                        released += index + 1
                    }
                    breadcrumbs?.action(nil, at: id)
                    try expand(id, pending, probe: probe)
                    guard let reply = next else { throw ComposedRefusal(action: "missing expansion answer") }
                    next = nil
                    return reply
                })
                next = question
                while let request = next {
                    next = nil
                    switch request {
                    case .topology:
                        guard evidence != nil else { throw GraphEvidenceError.missingGraph }
                        next = try evidence!.publish(to: &engine, starts: initialMachines)
                    case .temporalClaim(let claim):
                        // No admitted root: the only question is about a concrete rejected start.
                        // Bind the receipt to the exact candidate and property before acknowledging it.
                        if engine.exploredGraph.initial.isEmpty {
                            guard claims.indices.contains(claim.number - 1) else {
                                throw ComposedRefusal(action: "unknown temporal claim \(claim.number)")
                            }
                            let property = claims[claim.number - 1]
                            guard let boundary = evidence?.boundaryVisit(for: property),
                                  initialMachines.indices.contains(boundary - 1),
                                  evidence?.excludedStart(for: property) == initialMachines[boundary - 1].snapshot else {
                                throw GraphEvidenceError.invalidBoundary
                            }
                            let prefix = Trace(path: [], loop: [], edges: [])
                            next = try engine.ask(.checkedPrefix(trace: prefix, boundary: boundary))
                            let answer = try engine.takeAnswer()
                            guard answer.0 == claim && answer.1 == .violated && answer.2 == prefix else {
                                throw GraphEvidenceError.invalidBoundary
                            }
                            try evidence?.confirmExcludedStart(property)
                            decisiveArrivalExclusion = .excludedByStateConstraint
                            continue
                        }
                        next = request
                        return try settle(.exhausted)
                    case .verdict:
                        next = .finished(outcome: engine.searchedAll ? .exhausted : .stateLimit)
                    case .finished(let result):
                        try releaseHeldFailures()
                        switch result {
                        case .exhausted:
                            if !retainsGraph, let fairnessFailure { throw fairnessFailure }
                            return try settle(.exhausted)
                        case .violation: return try settle(.decisiveViolation)
                        case .reachability: return try settle(.decisiveReachability)
                        case .evaluationFailure:
                            guard let firstEvaluationFailure else { throw GraphEvidenceError.unexpectedCompletion }
                            var failed = summary(.evaluationFailure(firstEvaluationFailure))
                            failed.partialFindings = try finishEvidence()?.partialFindings()
                            return (failed, nil)
                        case .stateLimit:
                            let scoped = try errorWithScope(.stateLimitExceeded(maximumStates))
                            throw scoped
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
        return try drive()
    }
}
