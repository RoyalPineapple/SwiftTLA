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
    private var source: Checker.Output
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
        engine = CheckerRun(configuration: .init(budget: maximumStates, goals: 0, invariants: 0,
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
        var lookup: SeenIdentities<Machine.Snapshot>.Lookup?
        let outcome = try engine.review(permitted: permitted, constraint: { try machine.satisfiesStateConstraint() },
            identity: {
                let snapshot = machine.snapshot
                let result = seen.lookup(snapshot, hash: snapshot.hashValue)
                lookup = result
                return (result.id, false)
            })
        switch outcome {
        case .skipped, .retained: return
        case .admitted(let assigned):
            guard let lookup, assigned.number == seen.count + 1 else { throw ExplorationError.configurationMismatch }
            _ = seen.insert(machine.snapshot, at: lookup)
            waiting.append(machine)
        case .finished(.stateLimit): throw ExplorationError.stateLimitExceeded(maximumStates)
        default: throw ComposedRefusal(action: "replay arrival")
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
func _checkingMove<Model: _LinkedModel>(_ model: inout Model, _ turn: Model._Turn) throws -> Bool {
    try _takeOwnedMove(on: &model, includeStutters: false) { trial in
        var moved = false
        try _checkingAssertions(_AuthoredAssertions(sites: [])) {
            moved = try trial._take(turn, includeStutters: true)
        }
        return moved
    }
}

/// One run of the authored Checker. Keep its struct between replies so its graph and work tables stay in place.
/// Every reply settles before the next one.
public struct CheckerRun {
    private var held: _ModelRun<Replies>

    init(configuration: Checker.Configuration) {
        held = _ModelRun(model: Replies(checker: Checker(
            budget: configuration.budget, goals: configuration.goals, invariants: configuration.invariants,
            usesView: configuration.usesView, frozenFields: configuration.frozenFields,
            shorterStops: configuration.shorterStops, stopOnViolation: configuration.stopOnViolation,
            stopOnReachability: configuration.stopOnReachability, retainGraph: configuration.retainGraph,
            temporalClaims: configuration.temporalClaims)),
            // Only retained runs request a path. Streaming replies publish directly.
            fixedTurns: configuration.retainGraph ? Checker._fixedTurns : [])
    }

    /// Use the same deterministic run as sendTakingOnlyOutcome. The runtime schedules all owned turns and
    /// delivers the top model's outputs in order. Only the struct is needed between inputs.
    mutating func send(_ reply: Checker.StepInput) throws -> [Checker.Output] {
        var committed = 0
        var outputs: [Checker.Output] = []
        let accepted = try ChoicePicker.$current.withValue(nil) {
            try held.drive(input: reply, guarded: false, committed: &committed,
                           apply: { try $0.answer($1) }, take: _checkingMove,
                           publish: { model in
                outputs += model._said
                model._said.removeAll(keepingCapacity: true)
            }, settle: { _, _ in })
        }
        guard accepted else { throw ComposedRefusal(action: "\(reply)") }
        return outputs
    }

    var exploredGraph: StateGraph { held.model.checker.graph }
    var searchedAll: Bool { held.model.checker.searchedAll }
    var closedAllRows: Bool { held.model.checker.explore.exploration.outcome == .exhausted }

    private(set) var findings: Findings?
    private(set) var found = 0
    private(set) var findingPaths: [Int: Trace] = [:]
    private(set) var stops: [Int: Trace] = [:]
    private(set) var answered: (ClaimID, TemporalStatus, Trace)?
    /// Original zero-based slots with an observed terminal different from the selected representative.
    var excludedSlots: Set<Int> = []
    var checkedVisit: Int { held.model.checker.visits }
    var waitingClaim: Int { held.model.checker.pendingClaim }

    var level: Int { held.model.checker.explore.exploration.level }
    var freezeHits: [Int] { held.model.checker.explore.hits }
    var unfrozenMove: Bool { held.model.checker.explore.unfrozenMove }

    /// One settled exchange for streaming, typed rows and buffered sides. Reports are ordered, not
    /// questions. A replay may settle into another confirmation, a report and a question in one turn.
    typealias Confirmation = (_ from: Int, _ to: Int, _ slot: Int, _ startsTrace: Bool) throws -> Bool

    mutating func question(after answer: Checker.StepInput,
                           confirming confirm: Confirmation = { _, _, _, _ in throw ExplorationError.configurationMismatch }) throws -> Checker.Output? {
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
                    guard graph == exploredGraph else { throw ExplorationError.configurationMismatch }
                case .temporalVerdict(let claim, let status, let trace):
                    guard answered == nil else { throw ComposedRefusal(action: "unconsumed temporal result") }
                    answered = (claim, status, trace)
                case .confirm(let from, let to, let edge):
                    guard input == nil, question == nil else { throw ComposedRefusal(action: "overlapping replay") }
                    let legal = EngineGraphs.connects(edge, from: from.number, to: to.number, in: exploredGraph)
                    guard legal, !excludedSlots.contains(edge - 1) else {
                        throw ExplorationError.configurationMismatch
                    }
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
                         safetyProbe: (_ visit: Int) throws -> [Bool] = { _ in [] },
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
                let failed = try safetyProbe(checkedVisit)
                request = try ask(failed.isEmpty ? .probed : .observedBoundary(failed: .init(members: failed)))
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
                      confirming confirm: Confirmation = { _, _, _, _ in throw ExplorationError.configurationMismatch }) throws -> Checker.Output {
        guard let request = try question(after: answer, confirming: confirm) else {
            throw ComposedRefusal(action: "missing validation question")
        }
        return request
    }

    /// A reply is an owned call of the Checker's own action. The small @In domains enumerate its sample checks.
    /// This edge accepts graph-sized answers at the size of the query. The generated dispatch still runs the
    /// author's guards, choices and output handlers. No permission is installed on the caller's task or on other models.
    private struct Replies: _LinkedModel {
        typealias _Input = Checker.StepInput
        typealias _Said = Checker._Said
        typealias _Turn = Checker._Turn
        var checker: Checker

        mutating func _apply(_ reply: _Input) -> Bool {
            _stepInPlace { try answer(reply) } == true
        }

        mutating func answer(_ reply: _Input) throws -> Bool {
            switch reply {
            case .arrive(let changed, let containsGoal, _):
                guard changed.members.count == checker.frozenFields, containsGoal.members.count == checker.frozenFields else { return false }
            case .identity(let seen, _):
                guard seen >= 0, seen <= checker.explore.exploration.discovered else { return false }
            case .observedGoals(let found):
                guard found.members.count == checker.goals else { return false }
            case .safety(let broken):
                guard broken.members.count == checker.invariants else { return false }
            case .scopes(let mask, _):
                guard mask.members.count == checker.temporalClaims else { return false }
            case .observedBoundary(let failed):
                guard failed.members.count == checker.temporalClaims else { return false }
            case .judged, .checkedPrefix, .sealed:
                // The Checker validates the graph-sized witness on every entry path.
                break
            default:
                guard Checker.OwnMachine._admits(reply, on: checker) else { return false }
            }
            // Input steps have no enclosing member trial. Commit only after the assertion log closes.
            var next = checker
            do {
                try _checkingAssertions(_AuthoredAssertions(sites: [])) { _ = try next._performStep(reply) }
            } catch is Refusal {
                return false
            }
            checker = next
            return true
        }

        // All turns and outputs belong to the generated holder. Replies never reserve a mailbox.
        func _sameTurnState(as other: Self) -> Bool { checker._sameTurnState(as: other.checker) }
        static var _strong: Bool { Checker._strong }
        static func _holdsActions(_ turn: _Turn) -> Bool { Checker._holdsActions(turn) }
        static func _sends(_ turn: _Turn) -> LinkSlots { Checker._sends(turn) }
        static func _sends(_ input: _Input) -> LinkSlots { LinkSlots([_unboundedSaid]) }
        static func _port(_ said: _Said) -> Int { Checker._port(said) }
        var _said: [_Said] {
            get { checker._said }
            set { checker._said = newValue }
        }
        func _turns<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) {
            try checker._turns(visit)
        }
        mutating func _take(_ turn: _Turn) -> Bool {
            _stepInPlace { try _take(turn, includeStutters: false) } == true
        }

        mutating func _take(_ turn: _Turn, includeStutters: Bool) throws -> Bool {
            try checker._take(turn, includeStutters: includeStutters)
        }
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
            throw ExplorationError.configurationMismatch
        }
        initial.append(id)
    }

    mutating func append(from source: Int, to destination: Int, slot: Int) throws {
        guard source == offsets.count, slot == targets.count + 1, destination > 0 else {
            throw ExplorationError.configurationMismatch
        }
        targets.append(destination)
    }

    mutating func close(_ source: Int) throws {
        guard offsets.count == source else { throw ExplorationError.configurationMismatch }
        offsets.append(targets.count)
    }

    consuming func finish(count: Int, complete: Bool) throws -> StateGraph {
        guard offsets.count <= count + 1, !complete || offsets.count == count + 1 else {
            throw ExplorationError.configurationMismatch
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
        guard id.number == states.count + 1 else { throw ExplorationError.configurationMismatch }
        states.append(state)
    }

    // Only for non-root admitted or retained replies, in the engine's exact reply order.
    // The host passes the same redirect decision it just sent to arrival.identity.
    // The returned integer is the physical edge number in the unfiltered Explore graph.
    @discardableResult
    package mutating func append(_ move: Move, actual: State, redirected: Bool,
                                 visit: Int, keptInRow: Int) throws -> Int {
        guard keptInRow > 0, visit >= keptInRow else { throw ExplorationError.configurationMismatch }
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
            throw ExplorationError.configurationMismatch
        }
        let redirect = redirects[edge - 1]
        let ordinal = redirect?.visit ?? visits[edge - 1] ?? (edge - graph.offsets[source - 1])
        return (moves[edge - 1], redirect?.actual ?? states[destination - 1], ordinal, redirect != nil)
    }

    package func verify(_ graph: StateGraph) throws {
        guard states.count == graph.count, moves.count == graph.targets.count,
              EngineGraphs.isGraph(NumberedGraph(count: graph.count, offsets: graph.offsets, targets: graph.targets)),
              graph.initial.allSatisfy({ $0 > 0 && $0 <= graph.count }) else {
            throw ExplorationError.configurationMismatch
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
        initialOutcomes: InitialEvaluationOutcomes<Machine>,
        maximumStates: Int,
        checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool,
        stopOnReachability: Bool = false,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void
    ) throws -> MachineValidationSummary<Machine.Property> {
        try CheckerRun.runWithIdentity(initialMachines: initialOutcomes.states,
            initialFailure: initialOutcomes.firstFailure, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in machine.snapshot },
            usesView: false,
            emit: { event, _, _ in try emit(event) }).summary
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
        try CheckerRun.runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in machine.snapshot }, usesView: false,
            emit: { event, _, _ in try emit(event) }).summary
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
        try CheckerRun.runWithIdentity(initialMachines: initialOutcomes.states,
            initialFailure: initialOutcomes.firstFailure, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in try identity(machine) },
            usesView: true,
            emit: { event, _, _ in try emit(event) }).summary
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
        try CheckerRun.runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in try identity(machine) },
            usesView: true,
            emit: { event, _, _ in try emit(event) }).summary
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
        try CheckerRun.runWithIdentity(initialMachines: initialOutcomes.states,
            initialFailure: initialOutcomes.firstFailure, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: identity,
            usesView: true, generatedView: generatedView, emit: { event, _, _ in try emit(event) }).summary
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
        try CheckerRun.runWithIdentity(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: identity, usesView: true,
            emit: { event, _, _ in try emit(event) }).summary
    }
}

extension CheckerRun {
    /// Keep concrete states in the frontier. A verified strong equivalence changes only
    /// the visited key, with the same arrival checks as an ordinary exhaustive run.
    static func linkedSearch<Machine: StateMachine>(
        _ plan: LinkedSearch, initial: [Machine], maximumStates: Int, capture: LinkedCapture<Machine>? = nil
    ) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, retaining, observe in
            var admitted = 0
            do {
                return try CheckerRun.runWithIdentity(initialMachines: initial, initialFailure: nil, maximumStates: maximumStates,
                    checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                    fairness: fairness, identity: { machine, _ in
                        guard let snapshot = machine.snapshot as? SystemSnapshot else { throw LinkedPlanError.invalid }
                        return try plan.key(snapshot)
                    }, usesView: false, capture: capture, retaining: retaining, emit: { event, level, _ in
                        if case .state = event { admitted += 1 }
                        try observe(.init(event: event, checkingLevel: level, identity: nil))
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
                emit: { event, level, _ in try observe(.init(event: event, checkingLevel: level, identity: nil)) })
        }
    }

    /// A search that visits one state of each family of states a swap of `group` turns into each other. The state it
    /// keeps for a family is the first one it reached, so every path it reports is a run of the model.
    package static func symmetricSearch<Machine: StateMachine>(
        _ group: ValueSymmetryGroup, initial: [Machine], maximumStates: Int
    ) -> ReachabilityGraph<Machine>.Search {
        { checking, stopOnViolation, stopOnReachability, fairness, retaining, observe in
            try CheckerRun.runWithIdentity(initialMachines: initial, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness,
                identity: { machine, _ in group.canonical(try machine.formalProjection(of: machine.snapshot)) },
                usesView: true, searchIdentity: .symmetry, retaining: retaining,
                emit: { event, level, _ in try observe(.init(event: event, checkingLevel: level, identity: nil)) })
        }
    }

    package typealias Validation<Machine: StateMachine> = (
        summary: MachineValidationSummary<Machine.Property>, graph: CheckedGraph<Machine>?)

    package static func validate<Machine: StateMachine>(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        fairnessFailure: (any Error)? = nil, retaining: Bool,
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> Validation<Machine> {
        try validate(initialOutcomes: .init(states: initialMachines, failures: []), maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, fairnessFailure: fairnessFailure, retaining: retaining, observe: observe)
    }

    package static func validate<Machine: StateMachine>(
        initialOutcomes: InitialEvaluationOutcomes<Machine>, maximumStates: Int, checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        fairnessFailure: (any Error)? = nil, retaining: Bool,
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> Validation<Machine> {
        try runWithIdentity(initialMachines: initialOutcomes.states, initialFailure: initialOutcomes.firstFailure,
            maximumStates: maximumStates, checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: { machine, _ in machine.snapshot },
            usesView: false, retaining: retaining, fairnessFailure: fairnessFailure) { event, level, _ in
            try observe(.init(event: event, checkingLevel: level, identity: nil))
        }
    }

    package static func validate<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        fairnessFailure: (any Error)? = nil, retaining: Bool,
        identity: (Machine, Int) throws -> Identity, _generatedView generatedView: Bool = false,
        project: ((Identity) throws -> ValidationCaptureIdentity)? = nil,
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> Validation<Machine> {
        try validate(initialOutcomes: .init(states: initialMachines, failures: []), maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, fairnessFailure: fairnessFailure, retaining: retaining,
            identity: identity, _generatedView: generatedView, project: project, observe: observe)
    }

    package static func validate<Machine: StateMachine, Identity: Hashable & Sendable>(
        initialOutcomes: InitialEvaluationOutcomes<Machine>, maximumStates: Int, checking: ModelChecks<Machine.Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        fairnessFailure: (any Error)? = nil, retaining: Bool,
        identity: (Machine, Int) throws -> Identity, _generatedView generatedView: Bool = false,
        project: ((Identity) throws -> ValidationCaptureIdentity)? = nil,
        observe: (MachineValidationObservation<Machine>) throws -> Void
    ) throws -> Validation<Machine> {
        try runWithIdentity(initialMachines: initialOutcomes.states, initialFailure: initialOutcomes.firstFailure,
            maximumStates: maximumStates, checking: checking, stopOnViolation: stopOnViolation,
            stopOnReachability: stopOnReachability, fairness: fairness, identity: identity, usesView: true,
            generatedView: generatedView, retaining: retaining, fairnessFailure: fairnessFailure) { event, level, key in
            try observe(.init(event: event, checkingLevel: level, identity: try key.flatMap { try project?($0) }))
        }
    }

    fileprivate static func runWithIdentity<Machine: StateMachine, Identity: Hashable & Sendable>(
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
        retaining: Bool = false,
        fairnessFailure unresolved: (any Error)? = nil,
        emit: (MachineValidationEvent<Machine>, Int?, Identity?) throws -> Void
    ) throws -> Validation<Machine> {
        var writer: CheckedEvidence<Machine>? = retaining ? .init() : nil
        let directory = CheckBreadcrumbs.current?.beginSearch(retaining: retaining)
        var discovery: Discovery.Writer? = retaining ? .init(maximumStates: maximumStates, directory: directory) : nil
        return try search(initial: (initialMachines, initialFailure), request: (checking, maximumStates, capture),
            stopping: (stopOnViolation, stopOnReachability), scope: (fairness, unresolved),
            identity: identity, projection: (usesView, generatedView, identityKind),
            evidence: &writer, discovery: &discovery, emit: emit)
    }

    /// Synchronous visitors borrow the retained run's writer. No observer receives it.
    private static func search<Machine: StateMachine, Identity: Hashable & Sendable>(
        initial: (machines: [Machine], failure: NativeMachineEvaluationError?),
        request: (checks: ModelChecks<Machine.Property>, maximumStates: Int, capture: LinkedCapture<Machine>?),
        stopping: (violation: Bool, reachability: Bool),
        scope: (fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>], failure: (any Error)?),
        identity: (Machine, Int) throws -> Identity,
        projection: (usesView: Bool, generatedView: Bool, kind: NativeSearchIdentity?),
        evidence: inout CheckedEvidence<Machine>?,
        discovery: inout Discovery.Writer?,
        emit: (MachineValidationEvent<Machine>, Int?, Identity?) throws -> Void
    ) throws -> Validation<Machine> {
        let (initialMachines, initialFailure) = initial
        let (checking, maximumStates, capture) = request
        let (stopOnViolation, stopOnReachability) = stopping
        let (fairness, unresolved) = scope
        let (usesView, generatedView, identityKind) = projection
        let retaining = evidence != nil
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let retainsGraph = checking.retainsGraph || retaining
        let stopsOnEvaluationFailure = AdmissionPolicy.stopsOnEvaluationFailure(stopOnViolation: stopOnViolation, retainsGraph: checking.retainsGraph)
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
        let comparesRepresentatives = (usesView || stateComparison == .fingerprint64 || capture != nil)
            && (retainsGraph || checking.capturesIdentityEvidence)
        var identityEvidence: ValidationIdentityEvidence? = comparesRepresentatives ? .init() : nil
        var identityRepresentatives: [Machine.Snapshot]? = identityEvidence == nil || retaining ? nil : []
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
        let rows = checking.serviceReplies?.rows(for: Machine.self)
        let observations = rows?.observations ?? (observesContext ? CheckingContextObservations() : nil)
        var firstEvaluationFailure = initialFailure
        var orderedActionFailureHistory: [ValidationActionFailureOccurrence]? =
            checking.retainsOrderedActionFailureHistory && !stopOnViolation && !stopOnReachability
                && !checking.retainsGraph && initialFailure == nil ? [] : nil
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
        var fairnessFailure: (any Error)? = unresolved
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
                  decisiveArrivalExclusion: decisiveArrivalExclusion, checkingContextAccess: observesContext ? observations?.observed : nil,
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
            if let initialFailure { return (summary(.evaluationFailure(initialFailure)), nil) }
            throw ExplorationError.noInitialStates
        }
        let freeze = try checking.globalFreeze.map { try FreezeTraversal($0, observations: observations) }
        let frozenFields = checking.globalFreeze?.fields.count ?? 0
        let shorterStops = stopOnViolation && checking.checkDeadlock && freeze == nil && Machine.self is any LinkedProvider.Type
        let goalOrder = Machine.reachabilityProperties.filter { reachability.contains($0) }
        let invariantOrder = Machine.invariantProperties.filter(checking.properties.contains)
        let breadcrumbs = CheckBreadcrumbs.current
        breadcrumbs?.site("binding temporal claims")
        if let breadcrumbs {
            breadcrumbs.fairness(fairness.map { CheckReport<Machine>.FairnessScope($0).reportDescription })
        }
        let temporalProbeSelection = retainsGraph ? checking.properties : checking.boundaryTemporalProperties
        let temporalProbeConditions = try temporalProbeSelection.isEmpty
            ? [:] : first.temporalProperties(checking: temporalProbeSelection)
        let claims: [Machine.Property] = retaining ? temporalProbeConditions.keys.sorted {
            (Machine.formalPropertyNames[$0] ?? String(reflecting: $0)) <
                (Machine.formalPropertyNames[$1] ?? String(reflecting: $1))
        } : []
        evidence?.claims = claims
        evidence?.conditions = temporalProbeConditions
        // Bind once. An all-only safety leaf has an arrival question. A conditional
        // belongs to the judge and cannot create an early finite counterexample.
        let bindings = temporalProbeConditions.mapValues { FiniteSafety<Machine.Snapshot>($0) }
        evidence?.finiteBindings = bindings
        let ordered = bindings.keys.filter { !(bindings[$0]?.predicates.isEmpty ?? true) }.sorted {
            (Machine.formalPropertyNames[$0] ?? String(reflecting: $0)) <
                (Machine.formalPropertyNames[$1] ?? String(reflecting: $1))
        }
        // A mixed formula needs the judge's branch and fairness context. Only an
        // unconditional, wholly finite claim can decide the current safety reply.
        let decisive = stopOnViolation && retaining ? Set(ordered.filter { property in
            bindings[property]?.entirelyFinite == true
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

        func finishEvidence() throws -> CheckedGraph<Machine>? {
            guard let writer = evidence.take() else { return nil }
            let question: ClaimID? = if case .temporalClaim(let claim)? = next { claim } else { nil }
            guard let records = discovery.take() else { throw ExplorationError.configurationMismatch }
            return try writer.finish(engine, discovery: records.finish(), redirects: identityEvidence?.redirectedEdges ?? [], question: question)
        }

        func settle(_ completion: MachineValidationSummary<Machine.Property>.Completion) throws -> Validation<Machine> {
            breadcrumbs?.site("finishing exploration")
            let graph = try finishEvidence()
            return (summary(completion), graph)
        }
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

        func constraintHolds(_ machine: Machine, initial: Bool, predecessor: Int?) throws -> Bool {
            let started = constraintTime.start()
            breadcrumbs?.site("the state constraint")
            if let predecessor { breadcrumbs?.source(predecessor) }
            let result = try machine.satisfiesStateConstraint()
            constraintTime.finish(started)
            rows?.checked(machine, holds: result)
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
                             identity: Identity? = nil, excluded: Bool = false) throws -> [Bool] {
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
            breadcrumbs?.site("the invariants of an arrival")
            if let predecessor { breadcrumbs?.source(predecessor) }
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
                evidence?.record(event)
                try reportFailure(event, level: level, identity: identity)
            }
            return invariantOrder.map(failures.contains)
        }

        var reported: Set<Machine.Property> = []
        @discardableResult
        func observeSafety(from source: Machine?, to target: Machine,
                           predecessor: Int?, action: Machine.Action?, boundary: Bool,
                           deciding: Bool = false) throws -> Bool {
            guard !ordered.isEmpty else { return false }
            let occurrence = FiniteOccurrence()
            for property in ordered {
                guard let binding = bindings[property] else { throw ExplorationError.configurationMismatch }
                if !retaining && reported.contains(property) { continue }
                breadcrumbs?.temporal(property, at: predecessor)
                let bits = try binding.observe(from: source?.snapshot, to: target.snapshot, in: occurrence)
                guard bits.last == false else { continue }
                let last = bits.count - 1
                evidence?.reject(property, leaf: predecessor == nil ? last : last / 2,
                                 move: predecessor != nil && last % 2 == 1)
                let broken = deciding && decisive.contains(property)
                guard broken || (boundary && reported.insert(property).inserted) else { continue }
                let finding = MachineValidationEvent<Machine>.temporalSafetyProbeFailure(
                    property: property, snapshot: target.snapshot, predecessor: predecessor, action: action)
                evidence?.record(finding, decisive: broken)
                try reportFailure(finding)
                if broken { return true }
            }
            return false
        }

        func checkReachability(_ machine: Machine, atLevel level: Int, predecessor: Int?, action: Machine.Action?, identity: Identity? = nil) throws -> [Bool] {
            let started = reachabilityTime.start()
            breadcrumbs?.site("the reachability claims of an arrival")
            if let predecessor { breadcrumbs?.source(predecessor) }
            let matches = try machine.matchedReachabilityProperties(checking: checking.properties)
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
        func review(_ candidate: Machine, from parent: Machine? = nil, predecessor: Int? = nil,
                    action: Machine.Action? = nil, level: Int, permitted: Bool = true, choice: RecordedChoice? = nil) throws -> Bool {
            let initial = predecessor == nil
            evidence?.beginArrival(visit, host: engine.checkedVisit + 1)
            var observedSafety = false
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
            func retain(_ target: Int, discovered: Bool = false) throws {
                guard let predecessor, let action else { return }
                if redirected {
                    identityEvidence?.redirectedEdges.insert(edgeCount)
                    if retaining { engine.excludedSlots.insert(edgeCount) }
                }
                retainedInRow += 1
                try evidence?.retain(action, snapshot: snapshot, redirected: redirected, local: retainedInRow,
                                     source: predecessor, target: target, ordinal: actionVisits[action] ?? 1,
                                     choice: choice ?? recordedChoice())
                if discovered {
                    try evidence?.discovered(target, recording: &discovery, from: predecessor,
                                             on: parent ?? candidate, action: action, choice: choice)
                }
                edgeCount += 1
                try emitEvent(.edge(source: predecessor, action: action, target: target))
            }
            let question = try engine.review(changed: changed, containsGoal: goals, permitted: permitted, frozen: {
                exclusions?.frozenCandidates += 1
            }, account: {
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
            }, constraint: {
                let holds = try constraintHolds(candidate, initial: initial, predecessor: predecessor)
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
            }, safetyProbe: { visit in
                observedSafety = true
                try observeSafety(from: parent, to: candidate, predecessor: predecessor, action: action, boundary: true)
                return claims.map { evidence?.boundaryVisit(for: $0) == visit }
            }, goals: {
                try checkReachability(candidate, atLevel: level, predecessor: predecessor, action: action, identity: value)
            }, invariants: {
                // An exact repeat already passed its state predicates. Its physical
                // incoming transition is still a new occurrence.
                let repeated = !initial && !redirected && lookup?.id != nil
                var broken = repeated ? Array(repeating: false, count: invariantOrder.count)
                    : try checkInvariants(candidate, atLevel: level, predecessor: predecessor, action: action,
                                          identity: value, excluded: boundary != nil)
                // Admission, budget and the shorter-stop rule stay with Explore. Only a
                // concrete arrival in scope can break the extra finite safety bit.
                if !decisive.isEmpty {
                    var failed = false
                    if boundary == nil && !redirected && !broken.contains(true) {
                        observedSafety = true
                        failed = try observeSafety(from: parent, to: candidate, predecessor: predecessor, action: action,
                                                   boundary: false, deciding: true)
                    }
                    broken.append(failed)
                }
                return broken
            })
            // The engine probes exclusions and redirects during review. Bind every
            // remaining retained occurrence before assigning its state or edge slot.
            if retaining && !observedSafety && !redirected {
                switch question {
                case .admitted, .retained:
                    try observeSafety(from: parent, to: candidate, predecessor: predecessor, action: action, boundary: false)
                default: break
                }
            }
            switch question {
            case .skipped: return true
            case .retained(let assigned):
                guard let target = lookup?.id, target + 1 == assigned.number else { throw ExplorationError.configurationMismatch }
                try retain(target)
                return true
            case .admitted(let assigned):
                guard let lookup, let value, lookup.id == nil, assigned.number == seen.count + 1 else {
                    throw ExplorationError.configurationMismatch
                }
                let started = seenInsertTime.start()
                let id = seen.insert(value, at: lookup)
                seenInsertTime.finish(started)
                try evidence?.admit(snapshot, id: id, predecessor: predecessor)
                waiting.append(candidate)
                identityRepresentatives?.append(snapshot)
                representativeIdentities?.append(value)
                for scope in fairness.indices { fairnessEnabledness[scope].append(false) }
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

        func expand(_ source: Int, _ machine: Machine, probe: Bool) throws {
            if let breadcrumbs {
                context._checkingAction = { action in
                    breadcrumbs.action(action, at: source)
                }
            }
            let successorStartedAt = DispatchTime.now().uptimeNanoseconds
            defer {
                expansionNanoseconds += DispatchTime.now().uptimeNanoseconds - successorStartedAt
                successorCalls += 1
            }

            func candidates(_ visit: (Machine.Action, Machine) throws -> Bool,
                            onEvaluationFailure: (Machine.Action, NativeMachineEvaluationError) throws -> Bool) throws -> Bool {
                if let replies = checking.serviceReplies, rows != nil || !replies.stutters {
                    return try replies.visit(machine, checking: &context, visit, onEvaluationFailure: onEvaluationFailure)
                }
                return try machine.visitValidationOutcomes(checking: &context, visit, onEvaluationFailure: onEvaluationFailure)
            }
            if probe {
                var moved = false
                let found = try candidates({ _, _ in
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
                    evidence?.record(.deadlock(state: source))
                    try emitEvent(.deadlock(state: source))
                }
                next = try engine.ask(.checkedStop(stopped: stopped))
                return
            }
            let successorLevel = context.currentLevel + 1
            visit = 0
            actionVisits.removeAll(keepingCapacity: true)
            retainedInRow = 0
            capture?.begin(machine)
            if shorterStops { heldFailures = [] }
            var stateEvaluationFailed = false
            var inspectedDestinations: [ObservedBranchDestination?] = []
            var branchBatches: [[NativeBranchYield]] = []
            var delivered = 0
            var stoppedVisitor = false
            var permissions: [Bool] = []
            func inspect(_ action: Machine.Action, _ successor: Machine, choice: RecordedChoice? = nil) throws -> Bool {
                visit += 1
                if retaining { actionVisits[action, default: 0] += 1 }
                capture?.record(action, successor)
                let processingStartedAt = processingTime.start()
                defer { processingTime.finish(processingStartedAt) }
                guard sameConfiguration(successor) else { throw ExplorationError.configurationMismatch }
                var permitted = true
                if Machine.hasActionConstraint {
                    let started = actionConstraintTime.start()
                    if let breadcrumbs {
                        breadcrumbs.site("the action constraint on a step of " + _reportValue(action))
                        breadcrumbs.source(source)
                    }
                    permitted = try machine.satisfiesActionConstraint(to: successor, checking: &context)
                    actionConstraintTime.finish(started)
                    if rows != nil { permissions.append(permitted) }
                }
                let position = edgeCount
                // A step can yield several times. Once admission returns, generation belongs to this input again.
                defer {
                    breadcrumbs?.action(action, at: source)
                }
                let proceed = try review(successor, from: machine, predecessor: source, action: action,
                                         level: successorLevel, permitted: permitted, choice: choice)
                if recordsBranches {
                    switch next {
                    case .probeStop, .finished(.violation): inspectedDestinations.append(.violation)
                    default: inspectedDestinations.append(edgeCount > position ? .edge(position) : nil)
                    }
                }
                return proceed
            }
            func evaluationFailure(_ action: Machine.Action, _ reason: NativeMachineEvaluationError) throws -> Bool {
                visit += 1
                stateEvaluationFailed = true
                if firstEvaluationFailure == nil { firstEvaluationFailure = reason }
                let failure = MachineValidationEvent<Machine>.evaluationFailure(source: source, action: action, reason: reason)
                evidence?.record(failure)
                try emitEvent(failure)
                next = try engine.question(after: .evaluationFailed(stopNow: stopsOnEvaluationFailure))
                return next == nil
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
                // An action constraint defers admission until the visitor returns. Preserve
                // the choice while its script still denotes this exact occurrence.
                var row: [(Machine.Action, Result<Machine, NativeMachineEvaluationError>, RecordedChoice?)] = []
                hasSuccessor = try visitOutcomes({ action, successor in
                    row.append((action, .success(successor), retaining ? recordedChoice() : nil))
                    return true
                }, onEvaluationFailure: { action, reason in
                    row.append((action, .failure(reason), nil))
                    return !stopsOnEvaluationFailure
                })
                for (action, outcome, choice) in row {
                    let proceed: Bool
                    switch outcome {
                    case .success(let successor): proceed = try inspect(action, successor, choice: choice)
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
            if Machine.hasActionConstraint { rows?.admitted(from: machine, permissions: permissions) }
            capture?.end()
            branchEvidence?.record(branchBatches, for: inspectedDestinations, delivered: delivered, stoppedEarly: stoppedVisitor)
            guard next == nil else { return }
            try releaseHeldFailures()
            let moved = freeze == nil ? hasSuccessor : engine.unfrozenMove
            let stopped = try !stateEvaluationFailed && machine._isStopped(hasSuccessor: moved)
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
            guard try engine.send(.scopes(finite: .init(members: finite), moves: !decisive.isEmpty)).isEmpty else {
                throw ExplorationError.configurationMismatch
            }
        }
        next = try engine.ask(.start)
        do {
            while let request = next {
                next = nil
                switch request {
                case .initialStates:
                    if initialFailure != nil {
                        next = try engine.question(after: .evaluationFailed(stopNow: false))
                        guard next == nil else { continue }
                    }
                    for machine in initialMachines {
                        visit += 1
                        breadcrumbs?.site("checking the initial states")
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
                    breadcrumbs?.action(nil, at: id)
                    if case .probeStop = request { try expand(id, machine, probe: true) } else { try expand(id, machine, probe: false) }
                case .topology:
                    guard evidence != nil else { throw ExplorationError.configurationMismatch }
                    next = try evidence!.publish(to: &engine, starts: initialMachines)
                case .temporalClaim(let claim):
                    // No admitted root: the only question is about a concrete rejected start.
                    // Bind the receipt to the exact candidate and property before acknowledging it.
                    if engine.exploredGraph.initial.isEmpty {
                        guard claims.indices.contains(claim.number - 1) else {
                            throw ExplorationError.configurationMismatch
                        }
                        let property = claims[claim.number - 1]
                        guard let boundary = evidence?.boundaryVisit(for: property),
                              initialMachines.indices.contains(boundary - 1),
                              evidence?.excludedStart(for: property) == initialMachines[boundary - 1].snapshot else {
                            throw ExplorationError.configurationMismatch
                        }
                        let prefix = Trace(path: [], loop: [], edges: [])
                        next = try engine.ask(.checkedPrefix(trace: prefix, boundary: boundary))
                        let answer = try engine.takeAnswer()
                        guard answer.0 == claim && answer.1 == .violated && answer.2 == prefix else {
                            throw ExplorationError.configurationMismatch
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
                        guard let firstEvaluationFailure else { throw ExplorationError.configurationMismatch }
                        return try settle(.evaluationFailure(firstEvaluationFailure))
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
}
