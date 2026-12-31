#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation
import SwiftTLA
import SwiftTLACompilerStack

/// How a child process ends when the model did not crash.
///
/// The parent expects `.failure`, which matches every nonzero code and every signal, so Swift Testing never records an
/// issue of its own and the parent turns each outcome into at most one issue.
enum CheckChildExit: CInt {
    /// The child wrote its `CheckReport` on standard output.
    case reported = 70
    /// The child could not check the model and wrote why between the markers of `ChildOutput`.
    case failed = 71
}

/// Runs the model's check with the one checker, writes the `CheckReport` on standard output and ends the process.
/// `#check` calls it inside the first child.
@_documentation(visibility: internal)
public func _runCheckInChild<Machine: StateMachine>(
    recovering: Bool = false, named model: String, claims selection: [String], failing: [String], fairness: String?,
    maximumStates: Int, _ initialMachines: @escaping @Sendable () throws -> [Machine]
) -> Never {
    // A Swift Testing worker can have only 512 KiB on Darwin. The composed
    // checker and its owned searches outgrow that in unoptimized builds.
    // Enter once, before creating the child recorder or evaluating a start.
    let storageRoot = ReductionStorage.overrideRoot
    return CompilerStack.run {
        do {
            let recorder = ChildSite<Machine>()
            let report = try ReductionStorage.$overrideRoot.withValue(storageRoot) {
                try CheckBreadcrumbs.$current.withValue(recorder) {
                    try checkReport(recovering: recovering, named: model, claims: selection, failing: failing,
                                    fairness: fairness, maximumStates: maximumStates, initialMachines)
                }
            }
            recorder?.site("encoding the check report")
            let bytes = try ReportOutput.text(report)
            recorder?.site("writing the check report")
            writeUnbuffered(bytes, to: 1)
            recorder?.site("closing the checker child")
            finishChild(.reported)
        } catch let error as ClaimSelectionError {
            finishChild(.failed, message: error.description)
        } catch let error as PropertySelectionError {
            finishChild(.failed, message: error.description)
        } catch {
            finishChild(.failed, message: "\(model) could not be checked: \(error)")
        }
    }
}

/// Today's checker's report of a model, with `#check`'s arguments: swaps when the compiler proved some values alike,
/// otherwise the linked search.
package func checkReport<Machine: StateMachine>(
    recovering: Bool = false, named model: String, claims selection: [String], failing: [String], fairness: String?,
    maximumStates: Int, _ initialMachines: @escaping @Sendable () throws -> [Machine]
) throws -> CheckReport {
    let claims = try ClaimSelection<Machine>(model: model, selection: selection, failing: failing)
    try PropertySelectionError.check(fairness, of: model, kind: "@Fairness group", among: Machine._fairnessGroupNames)
    var runs: RunEvidence<Machine>?
    // A stop is a finding only while at least one process has work left.
    func request(_ claims: ClaimSelection<Machine>, stopping: Bool) -> CheckRequest<Machine> {
        var request = CheckRequest<Machine>(model, checking: claims.checked, expectingViolations: claims.failing,
            deadlock: stopping && Machine._checksStopping(wires: claims.checksStuck) ? .satisfied : nil, fairness: fairness,
            starts: { _ in try initialMachines() })
        request.collectRuns = Machine.self is any ActorMachine.Type
        return request
    }
    let whole = request(claims, stopping: true)
    try CheckSetup(claims: claims.checked.map(ClaimSelection<Machine>.name).sorted(), claimsLeftOut: claims.leftOut,
                   constraints: Machine.stateConstraintNames + Machine.actionConstraintNames, fairness: nil).write()
    CheckBreadcrumbs.current?.site("building the initial states")
    let initial = try whole.initialMachines()
    CheckBreadcrumbs.current?.site("preparing the search")
    var report: CheckReport
    if !recovering,
       var swapped = try SwappedCheck(initial: initial, claims: claims, maximumStates: maximumStates,
                                      request: request) {
        report = try swapped.report(runs: &runs)
            ?? linkedReport(whole, initial: initial, claims: claims, runs: &runs, maximumStates: maximumStates, recovering: false)
        report.swapsUnavailable = swapped.unavailable
    } else {
        report = try linkedReport(whole, initial: initial, claims: claims, runs: &runs, maximumStates: maximumStates,
                                  recovering: recovering)
    }
    if report.outcome == .held, let running = Machine.self as? any ActorMachine.Type {
        report = try settling(report, running, starts: initial, evidence: &runs, maximumStates: maximumStates)
    }
    CheckBreadcrumbs.current?.site("returning the check report")
    return report
}

/// The built-in claim's name, as a report gives it when the check could not decide it.
let settleClaimName = "every input leads to idle"

private enum SettlementError: Error { case missingRunEvidence }

/// The built-in claim "every input leads to idle", for a model with an input whose claims hold: the running model's
/// inside steps stop after every input and at the start, and no run takes more steps than a running model allows.
/// A model that takes no input in any state it reaches has no `send` to hang, so a process of it may run for ever.
private func settling<Running: ActorMachine, Subject: StateMachine>(
    _ report: CheckReport, _: Running.Type, starts: [Subject], evidence: inout RunEvidence<Subject>?,
    maximumStates: Int) throws -> CheckReport {
    guard !starts.isEmpty else { return report }
    guard let machines = starts as? [Running], let first = machines.first,
          var captured = evidence.take() as? RunEvidence<Running> else {
        throw SettlementError.missingRunEvidence
    }
    func trace(_ path: _SettleVerdict<Running>.Path, cycleStart: Int? = nil) throws -> CheckReport.Trace {
        var receipts: [Int: TurnReceipt] = [:]
        let steps = path.enumerated().map { index, step in
            if let receipt = step.receipt { receipts[index] = receipt }
            return (action: step.action, state: step.machine.snapshot)
        }
        return try SearchTraces<Running>.trace(steps, receipts: receipts, cycleStart: cycleStart, describedBy: first)
    }
    var report = report
    let verdict = try Running._checkSettling(from: machines, maximumStates: maximumStates, evidence: &captured)
    switch verdict {
    case .settles(let longest):
        report.longestRun = longest
    case .takesNoInput:
        report.idleNotJudged = "the model has no input, so whether its own steps stop is not checked"

    case .runsForever(let path, let cycleStart):
        report.outcome = .neverIdle
        report.trace = try trace(path, cycleStart: cycleStart)
    case .runsPastGuard(let path, let steps, let limit):
        report.outcome = .runsPastGuard(steps: steps, guard: limit)
        report.trace = try trace(path)
    case .stateLimitReached, .noBound:
        // The claims held: only the built-in claim is not decided. Its own search passed the state limit, or found a
        // cycle the round robin leaves, whose length it cannot compare with the step guard.
        report.outcome = .undetermined(settleClaimName)
    }
    return report
}

/// Speculative execution can visit inputs no reachable parent ever sends. A Swift trap
/// during that phase must be retried on the composed machine in a fresh child.
private func linkedReport<Machine: StateMachine>(
    _ request: CheckRequest<Machine>, initial: [Machine], claims: ClaimSelection<Machine>,
    runs: inout RunEvidence<Machine>?, maximumStates: Int, recovering: Bool
) throws -> CheckReport {
    guard let first = initial.first else { throw ExplorationError.noInitialStates }
    if !recovering && Machine.wireQueueCapacity != nil { writeUnbuffered(ReportOutput.discovery, to: 1) }
    let storage = ReductionStorage.local
    var plan = try request.linkedSearch(initial: initial, maximumStates: maximumStates, recovery: recovering,
                                        storage: recovering ? nil : storage)
    if !recovering && Machine.wireQueueCapacity != nil { writeUnbuffered(ReportOutput.discovered, to: 1) }
    var exhausted = false
    func run(_ initialPlan: LinkedSearch, recording: LinkedCapture<Machine>? = nil, unavailable: String? = nil) throws -> CheckReport {
        CheckBreadcrumbs.current?.site("starting the search")
        plan = initialPlan
        let search = try request.checkReport(initial: initial, maximumStates: maximumStates, plan: initialPlan, capture: recording) { event in
            switch event {
            case .began: writeUnbuffered(ReportOutput.discovery, to: 1)
            case .finished(let resolved):
                plan = resolved
                writeUnbuffered(ReportOutput.discovered, to: 1)
            }
        }
        runs = search.runs
        CheckBreadcrumbs.current?.site("building the check report")
        var report = try CheckReport(model: request.name, search: search, describedBy: first, claims: claims)
        if !plan.roles.isEmpty { report.linkedRoles = plan.roles }
        if case .exhausted = search.outcome, recording != nil { exhausted = true }
        report.reductionUnavailable = recording == nil ? unavailable : "search did not exhaust"
        CheckBreadcrumbs.current?.site("returning from the search")
        return report
    }
    // The first child stopped in discovery, so this one searches the concrete model alone.
    if recovering { return try run(plan).recovered(because: .discoveryStopped) }
    let capture: LinkedCapture<Machine>?
    let unavailable: String?
    switch LinkedCapture.prepare(request, initial: initial, maximumStates: maximumStates, plan: plan) {
    case .capture(let prepared): (capture, unavailable) = (prepared, nil)
    case .unavailable(let reason): (capture, unavailable) = (nil, reason)
    }
    // A reduced run can still fail witness replay. Publish only after that check succeeds.
    func publish(_ result: CheckReport) throws -> CheckReport {
        guard exhausted, let capture else { return result }
        var report = result
        guard let storage else {
            report.reductionUnavailable = "no .build directory to keep it in"
            return report
        }
        do {
            report.reduction = try capture.publish(storage: storage)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            report.reduction = nil
        }
        report.reductionUnavailable = report.reduction == nil ? "incomplete local evidence or unavailable storage" : nil
        return report
    }
    // The concrete search gets the whole limit: a model that fits it never fails because reduction came first.
    func recover(because reason: CheckReport.Recovery.Reason) throws -> CheckReport {
        try run(request.linkedSearch(initial: initial, maximumStates: maximumStates, recovery: true)).recovered(because: reason)
    }
    var report: CheckReport
    do {
        report = try run(plan, recording: capture, unavailable: unavailable)
    } catch is LinkedProjectionFailure {
        return try recover(because: .projectionFailed)
    }
    guard plan.reduced else { return try publish(report) }
    report.exploredKeys = report.distinctStates
    report.distinctStates = nil
    // A nil property is a trace that ends in a stop.
    func verify(_ trace: CheckReport.Trace, property: Machine.Property?) throws {
        try Task.checkCancellation()
        let turns = trace.steps.compactMap(\.turn)
        guard !turns.isEmpty, turns.count == trace.steps.count else { throw CheckReportUnavailable(model: request.name) }
        do {
            try request.verifyLinkedWitness(initial: initial, property: property, turns: turns)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The classes that led here are wrong for this code. No later check may use them.
            try? storage?.evict(Set(plan.roles.compactMap { $0.reduction?.handle }))
            throw error
        }
    }
    do {
        var witnesses = report.witnesses
        // A stuck message is a stop: its trace is replayed as one below.
        let stuck = report.outcome == .violated(SystemFormalNames.stuckCheckName)
        if case .violated(let name) = report.outcome, !stuck {
            guard let trace = report.trace else { throw CheckReportUnavailable(model: request.name) }
            witnesses[name] = trace
        }
        guard report.claims.allSatisfy({ $0.value != .reached || witnesses[$0.key] != nil })
        else { throw CheckReportUnavailable(model: request.name) }
        for (name, trace) in witnesses {
            guard let property = claims.checked.first(where: { ClaimSelection<Machine>.name($0) == name }) else {
                throw CheckReportUnavailable(model: request.name)
            }
            try verify(trace, property: property)
        }
        var stopped = false
        if report.outcome == .stopped || stuck {
            guard let trace = report.trace else { throw CheckReportUnavailable(model: request.name) }
            try verify(trace, property: nil)
            stopped = true
        }
        if !witnesses.isEmpty || stopped { report.replayedLinkedWitnesses = true }
        return try publish(report)
    } catch is CancellationError {
        throw CancellationError()
    } catch {
        return try recover(because: .replayFailed)
    }
}

/// `fairness:` named a property of the model that is not a `@Fairness` group.
struct PropertySelectionError: Error, CustomStringConvertible {
    let description: String

    static func check(_ name: String?, of model: String, kind: String, among names: [String]) throws {
        guard let name, !names.contains(name) else { return }
        throw Self(description: "`\(name)` is not a \(kind) of \(model). Its \(kind)s are: "
            + (names.isEmpty ? "none" : names.sorted().joined(separator: ", ")) + ".")
    }
}

/// Select both lists by Swift name. An entirely unqualified check covers every claim.
struct ClaimSelection<Machine: StateMachine> {
    let checked: Set<Machine.Property>
    /// The checked claims `failing:` named: the test expects each to fail.
    let failing: Set<Machine.Property>
    let leftOut: [String]

    /// A claim's name in the report: its Swift name, `role.name` for a member's claim, or the checker's name for a
    /// check the model did not write, such as a wire's capacity.
    static func name(_ property: Machine.Property) -> String {
        Machine.claimSwiftNames[property] ?? Machine.propertyDisplayNames[property] ?? String(describing: property)
    }

    init(checked: Set<Machine.Property>, failing: Set<Machine.Property>, leftOut: [String]) {
        self.checked = checked
        self.failing = failing
        self.leftOut = leftOut
    }

    /// The same check of only `subset`: the claims it leaves out were still selected, so they are not left out.
    func only(_ subset: Set<Machine.Property>) -> Self {
        .init(checked: checked.intersection(subset), failing: failing.intersection(subset), leftOut: leftOut)
    }

    init(model: String, selection: [String], failing: [String] = []) throws(ClaimSelectionError) {
        let all = Machine.Property.allCases
        func claims(_ names: [String]) throws(ClaimSelectionError) -> Set<Machine.Property> {
            var claims: Set<Machine.Property> = []
            for name in names {
                guard let property = all.first(where: { Self.name($0) == name }) else {
                    throw ClaimSelectionError(model: model, name: name, claims: all.map(Self.name).sorted())
                }
                claims.insert(property)
            }
            return claims
        }
        self.failing = try claims(failing)
        let checked = selection.isEmpty && failing.isEmpty ? Set(all) : try claims(selection).union(self.failing)
        self.checked = checked
        var leftOut = all.filter { !checked.contains($0) }.map(Self.name)
        // `NoStuckMailbox` goes with the wires' other built-in claims: a check that leaves them out leaves it out.
        if Machine.wireQueueCapacity != nil, leftOut.contains(SystemFormalNames.unacceptedCheckName) {
            leftOut.append(SystemFormalNames.stuckCheckName)
        }
        self.leftOut = leftOut.sorted()
    }

    /// Whether the check looks for a message that waits for good (`NoStuckMailbox`).
    var checksStuck: Bool { Machine.wireQueueCapacity != nil && !leftOut.contains(SystemFormalNames.stuckCheckName) }
}

/// `claims:` named something of the model that is not one of its claims. Swift already refuses a name that is no
/// member of the model.
struct ClaimSelectionError: Error, CustomStringConvertible {
    let model: String
    let name: String
    let claims: [String]

    var description: String {
        "`\(name)` is not a claim of \(model). Its claims are: "
            + (claims.isEmpty ? "none" : claims.joined(separator: ", ")) + "."
    }
}

extension CheckReport {
    /// Each search contributes its own ranked claims. Only the first search checks stopping.
    /// A violation ends the plan, so earlier evidence can only be a stop, limit or unknown.
    static func verdict(
        _ ordered: [(key: String, value: CheckVerdict.Claim)], deadlock: CheckVerdict.Deadlock,
        stateLimit: Bool, prior: CheckReport?, trace: (Outcome) throws -> Trace?
    ) rethrows -> (Outcome, Trace?) {
        var claims = ordered
        if case .undetermined(let name)? = prior?.outcome { claims.insert((name, .undetermined), at: 0) }
        let ranked = claims.map(\.value)
        let violation = CheckVerdict.firstRank(.violated, in: ranked)
        let missing = CheckVerdict.firstRank(.undetermined, in: ranked)
        let decision = CheckVerdict.chooseReport(firstViolation: violation, firstUndetermined: missing,
            deadlock: prior?.outcome == .stopped ? .present : deadlock, stateLimit: stateLimit || prior?.outcome == .stateLimitReached)
        let outcome: Outcome = switch decision {
        case .violated: .violated(claims[violation].key)
        case .deadlock: .stopped
        case .stateLimit: .stateLimitReached
        case .undeterminedClaim: .undetermined(claims[missing].key)
        case .undeterminedDeadlock: .undetermined("stopping")
        case .held: .held
        case .pending: preconditionFailure("Check verdict has not been decided")
        }
        if let prior, prior.outcome == outcome { return (outcome, prior.trace) }
        return (outcome, try trace(outcome))
    }

    /// The report of the checker's search: its outcome, its counts and the checker's own traces.
    /// `machine` is one of the check's machines: each describes the snapshot it is given the same way.
    init<Machine: StateMachine>(model: String, search: SwiftTLA.CheckReport<Machine>, describedBy machine: Machine,
                                claims selection: ClaimSelection<Machine>,
                                swaps: (scope: ValueSymmetryPlan<Machine.Property>.Search, prior: CheckReport?)? = nil) throws {
        let prior = swaps?.prior
        let name = ClaimSelection<Machine>.name
        let goals = Set(Machine.reachabilityProperties)
        var observations: [String: CheckVerdict.Claim] = [:]
        var named: [String: Machine.Property] = [:]
        for property in search.checking.properties {
            let observed = search.propertyResults[property]?.observed
            observations[name(property)] = CheckVerdict.claim(goal: goals.contains(property), observed: .init(observed))
            named[name(property)] = property
        }
        var claims = prior?.claims ?? [:]
        for (key, claim) in observations {
            claims[key] = switch claim {
            case .reached: .reached
            case .notReached: .notReached
            case .held: .held
            case .violated: .violated
            case .undetermined: .undetermined
            }
        }
        let coverage = search.coverage
        let ordered = observations.sorted { $0.key < $1.key }
        let deadlock: CheckVerdict.Deadlock = switch search.deadlockResult {
        case nil: .notSelected
        case .some(let result): switch result.observed {
            case .satisfied: .absent
            case .violated: .present
            case nil: .undetermined
            }
        }
        let traces = SearchTraces(search: search, machine: machine)
        let limited = coverage.stopReason == .stateLimit
        var stop: (trace: CheckReport.Trace, end: Machine.Identity?)?
        var (outcome, trace) = try Self.verdict(ordered, deadlock: deadlock, stateLimit: limited, prior: prior) { outcome in
            switch outcome {
            case .violated(let claim): return try named[claim].flatMap(traces.violation)
            case .stopped:
                stop = try traces.stopFinding()
                return stop?.trace
            default: return nil
            }
        }
        // A stop where a message waits and no step at all can run is the built-in claim `NoStuckMailbox`, as the
        // export names it, and not an unfinished process.
        if outcome == .stopped, let end = stop?.end, try machine._isStuck(end) {
            outcome = .violated(SystemFormalNames.stuckCheckName)
            claims[SystemFormalNames.stuckCheckName] = .violated
        }
        var witnesses = prior?.witnesses ?? [:]
        for (property, goal) in search.goals {
            if case .reached(let path, _) = goal {
                witnesses[name(property)] = try traces.trace(path, receipts: search.arrivalReceipts[property] ?? [:])
            }
        }
        let traversal = swaps == nil ? coverage.context.traversal : nil
        self.init(model: model, outcome: outcome, claims: claims, claimsLeftOut: selection.leftOut,
                  constraintsApplied: Machine.stateConstraintNames + Machine.actionConstraintNames,
                  fairnessAssumed: prior?.fairnessAssumed ?? (coverage.context.fairnessResolution == .resolved
                      ? coverage.context.traversalFairness.map(\.reportDescription) : []),
                  maximumStates: search.maximumStates,
                  distinctStates: traversal?.distinctStates, transitions: traversal?.retainedTransitions,
                  depth: traversal?.maximumLevel, trace: trace, witnesses: witnesses, copies: machine.copyBounds)
        if let swaps {
            let counts = coverage.context.traversal
            swappedSearches = prior?.swappedSearches ?? []
            swappedSearches?.append(.init(claims: ordered.map(\.key), swapped: swaps.scope.swapped.map(\.reportText),
                fixed: swaps.scope.fixed.map(\.reportText), states: counts?.distinctStates, transitions: counts?.retainedTransitions,
                depth: counts?.maximumLevel, reachedLimit: limited))
        }
        if case .violated(let claim) = outcome, let property = named[claim] {
            violatedId = search.violatedTemporalIds[property]
        }
        if coverage.searchIdentity == .view, coverage.stateComparison == .fingerprint64, let states = distinctStates {
            viewFingerprintCollisionOdds = NativeStateComparison.fingerprintCollisionEstimate(storedIdentities: states)
        }
    }
}

/// The traces of the checker's own search: its counterexample, its graph's shortest paths and its fair cycles. The
/// check does not search again for them.
struct SearchTraces<Machine: StateMachine> {
    typealias Path = [(action: Machine.Action?, state: Machine.Identity)]

    let search: SwiftTLA.CheckReport<Machine>
    /// A machine of the check, which describes each snapshot it is given.
    let machine: Machine

    /// The steps to a state where `property` fails: the counterexample the search stopped at, or the shortest path
    /// in its graph to such a state, or the failing behavior of a temporal claim.
    func violation(_ property: Machine.Property) throws -> CheckReport.Trace? {
        switch search.outcome {
        case .counterexample(let witness) where witness.violations.contains(.invariant(property)):
            return try trace(witness.trace, receipts: witness.turnReceipts)
        case .exhausted(let graph):
            if let analysis = graph.temporalResults[property] {
                if let lasso = analysis.witness, let start = lasso.prefix.first {
                    let prefix = Array(zip(lasso.prefixActions, lasso.prefix.dropFirst()))
                    let cycle = Array(zip(lasso.cycleActions, lasso.cycle.dropFirst()))
                    let path: Path = [(action: nil, state: start)] + (prefix + cycle).map { (action: $0.0, state: $0.1) }
                    let fairness = graph.selectedFairness
                    let untaken = UntakenCycleActions(possible: lasso.cycle.map { Array(graph.actions(leaving: $0)) },
                        taken: lasso.cycleActions, isFair: { action in fairness.contains { $0.matches(action) } },
                        name: { UntakenCycleActions.name(of: $0) })
                    return try trace(path, receipts: graph.temporalReceipts[property] ?? [:],
                                     cycleStart: lasso.prefix.count - 1, untaken: untaken)
                }
                if let prefix = analysis.safetyPrefix, let start = prefix.states.first {
                    let path: Path = [(action: nil, state: start)]
                        + zip(prefix.actions, prefix.states.dropFirst()).map { (action: $0.0, state: $0.1) }
                    return try trace(path, receipts: graph.temporalReceipts[property] ?? [:])
                }
                return nil
            }
            return try finding(.invariant(property), in: graph)
        case .counterexample, .incomplete:
            guard let path = search.partialSafety[property] else { return nil }
            return try trace(path, receipts: search.arrivalReceipts[property] ?? [:])
        }
    }

    /// The steps to a reached state where no step is possible.
    func stop() throws -> CheckReport.Trace? { try stopFinding()?.trace }

    /// The steps to the reported stop, and the state it ends at.
    func stopFinding() throws -> (trace: CheckReport.Trace, end: Machine.Identity?)? {
        switch search.outcome {
        case .counterexample(let witness) where witness.violations.contains(.deadlock):
            return (try trace(witness.trace, receipts: witness.turnReceipts), witness.trace.last?.state)
        case .exhausted(let graph):
            return try graph.reportedViolation(of: .deadlock, render: { (try trace($0, receipts: $1), $0.last?.state) },
                precedes: { CheckReportText.steps($0.0, verbose: true).joined() < CheckReportText.steps($1.0, verbose: true).joined() })
        case .counterexample, .incomplete:
            return nil
        }
    }

    private func finding(_ violation: SafetyViolation<Machine.Property>, in graph: ReachabilityGraph<Machine>) throws -> CheckReport.Trace? {
        try graph.reportedViolation(of: violation, render: { try trace($0, receipts: $1) }, precedes: {
            CheckReportText.steps($0, verbose: true).joined() < CheckReportText.steps($1, verbose: true).joined()
        })
    }

    func trace(_ path: Path, receipts: [Int: TurnReceipt] = [:], cycleStart: Int? = nil, untaken: UntakenCycleActions? = nil) throws -> CheckReport.Trace {
        try Self.trace(path, receipts: receipts, cycleStart: cycleStart, untaken: untaken, describedBy: machine)
    }

    /// The steps of `path`, each state described by `machine`.
    static func trace(_ path: Path, receipts: [Int: TurnReceipt] = [:], cycleStart: Int? = nil, untaken: UntakenCycleActions? = nil,
                      describedBy machine: Machine) throws -> CheckReport.Trace {
        var previous: Machine.Identity?
        let steps = try path.enumerated().map { index, entry in
            defer { previous = entry.state }
            let turn = try machine._recordedTurn(entry.action, from: previous, to: entry.state, receipt: receipts[index])
            return try Self.step(entry.action, entry.state, describedBy: machine, turn: turn, receipt: receipts[index])
        }
        return CheckReport.Trace(steps: steps, cycleStart: cycleStart, alwaysPossible: untaken?.alwaysPossible ?? [],
                                 repeatedlyPossible: untaken?.repeatedlyPossible ?? [])
    }

    static func step(_ action: Machine.Action?, _ state: Machine.Identity, describedBy machine: Machine,
                     turn: RecordedTurn? = nil, receipt: TurnReceipt? = nil) throws
        -> CheckReport.Step {
        let call = action.map { _reportValue($0) }
        let fields = try machine.describeFieldsForReport(state)
        var step = CheckReport.Step(action: call, arguments: call.map(ActionText.arguments) ?? [:],
                                    state: Dictionary(fields.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first }), turn: turn)
        if turn == nil { step.leafChoice = receipt?.choice }
        return step
    }
}

/// The arguments of an action, read from the text Swift prints for it: `sell(seat: 3)` has `seat` = `3`.
enum ActionText {
    /// Each argument by its label, or by its position when it has none. Commas inside brackets, parentheses and
    /// quotes belong to the value.
    static func arguments(_ call: String) -> [String: String] {
        guard let open = call.firstIndex(of: "("), call.hasSuffix(")") else { return [:] }
        let inner = call[call.index(after: open)..<call.index(before: call.endIndex)]
        var parts: [Substring] = [], depth = 0, quoted = false, start = inner.startIndex
        for index in inner.indices {
            let character = inner[index]
            if character == "\"" {
                quoted.toggle()
            } else if quoted {
                continue
            } else if "([{".contains(character) {
                depth += 1
            } else if ")]}".contains(character) {
                depth -= 1
            } else if character == ",", depth == 0 {
                parts.append(inner[start..<index])
                start = inner.index(after: index)
            }
        }
        parts.append(inner[start...])
        var result: [String: String] = [:]
        for (position, part) in parts.enumerated() {
            let text = part.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            if let colon = text.range(of: ": "), text[..<colon.lowerBound].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
               !text[..<colon.lowerBound].isEmpty {
                result[String(text[..<colon.lowerBound])] = String(text[colon.upperBound...])
            } else {
                result[String(position)] = text
            }
        }
        return result
    }
}

/// Runs the author's `@Assumption` getters of an assumption-only model, writes the `CheckReport` on standard output and
/// ends the process. Before each getter runs it writes which one, so a trap in it is reported as a crash in that
/// assumption. `#check` calls it inside the child.
@_documentation(visibility: internal)
public func _runAssumptionsInChild(
    named model: String, assumptions names: [String], _ evaluate: @escaping @Sendable () throws -> AssumptionEvaluation
) -> Never {
    do {
        try CheckSetup(claims: names, claimsLeftOut: [], constraints: [], fairness: nil).write()
        let evaluation = try AssumptionPrints.$willEvaluate.withValue({ writeToStandardError("SWIFTTLA-ASSUMPTION " + $0 + "\n") }) {
            try evaluate()
        }
        // The assumptions run in order until one is false; the ones after it did not run.
        let ran = evaluation.assumptionsEvaluated
        let failed = evaluation.satisfied ? nil : ran - 1
        let claims = Dictionary(uniqueKeysWithValues: names.enumerated().map { index, name in
            (name, index >= ran ? CheckReport.ClaimResult.undetermined : index == failed ? .violated : .held)
        })
        let outcome: CheckReport.Outcome = failed.map { .violated(names[$0]) } ?? .held
        let report = CheckReport(model: model, outcome: outcome, claims: claims, claimsLeftOut: [], constraintsApplied: [],
                                 fairnessAssumed: [], maximumStates: 0, distinctStates: 0, transitions: 0, depth: 0,
                                 trace: nil, witnesses: [:])
        try writeUnbuffered(ReportOutput.text(report), to: 1)
        finishChild(.reported)
    } catch {
        finishChild(.failed, message: "\(model) could not be checked: \(error)")
    }
}

/// Published once, before the child builds the initial states.
struct CheckSetup: Codable, Equatable {
    var claims: [String]
    var claimsLeftOut: [String]
    var constraints: [String]
    var fairness: [String]?

    static let marker = "SWIFTTLA-SETUP "
    func write() throws {
        let json = try JSONEncoder().encode(self)
        writeToStandardError(Self.marker + String(decoding: json, as: UTF8.self) + "\n")
    }
}

/// Writes the message for the parent and ends the child. The bytes go straight to the file descriptor, unbuffered, so
/// nothing is lost when `exit` runs.
func finishChild(_ outcome: CheckChildExit, message: String? = nil) -> Never {
    if let message { writeToStandardError(ChildOutput.begin + "\n" + message + "\n" + ChildOutput.end + "\n") }
    exit(outcome.rawValue)
}

/// Writes with `write(2)` and no buffer: a trace line must already be out of the process when the next step traps.
func writeToStandardError(_ text: String) {
    writeUnbuffered(text, to: 2)
}

/// Writes all of `text` to a file descriptor, unbuffered, so nothing waits in a buffer when the process ends.
func writeUnbuffered(_ text: String, to descriptor: CInt) {
    var bytes = Array(text.utf8)[...]
    while !bytes.isEmpty {
        let written = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        guard written > 0 else { return }
        bytes = bytes.dropFirst(written)
    }
}
