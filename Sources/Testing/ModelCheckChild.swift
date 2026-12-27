#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation
import SwiftTLA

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
    do {
        let report = try checkReport(recovering: recovering, named: model, claims: selection, failing: failing,
                                     fairness: fairness, maximumStates: maximumStates, initialMachines)
        try writeUnbuffered(ReportOutput.text(report), to: 1)
        finishChild(.reported)
    } catch let error as ClaimSelectionError {
        finishChild(.failed, message: error.description)
    } catch let error as PropertySelectionError {
        finishChild(.failed, message: error.description)
    } catch {
        finishChild(.failed, message: "\(model) could not be checked: \(error)")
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
    // A stop is a finding only for a model with a process: a state where a process has not finished and no step is
    // possible. A state where every process has finished steps to itself, so it is never a stop.
    func request(_ claims: ClaimSelection<Machine>, stopping: Bool) -> CheckRequest<Machine> {
        CheckRequest<Machine>(model, checking: claims.checked, expectingViolations: claims.failing,
            deadlock: stopping && Machine._checksStopping ? .satisfied : nil, fairness: fairness,
            starts: { _ in .init(states: try initialMachines(), failures: []) })
    }
    var whole = request(claims, stopping: true)
    if Machine.self is any ServiceMachine.Type { whole.serviceReplies = .init() }
    let initial = try whole.initialMachines()
    var report: CheckReport
    if !recovering,
       var swapped = try SwappedCheck(initial: initial, claims: claims, maximumStates: maximumStates,
                                      request: request) {
        report = try swapped.report()
            ?? linkedReport(whole, initial: initial, claims: claims, maximumStates: maximumStates, recovering: false)
        report.swapsUnavailable = swapped.unavailable
    } else {
        report = try linkedReport(whole, initial: initial, claims: claims, maximumStates: maximumStates,
                                  recovering: recovering)
    }
    if report.outcome == .held, let running = Machine.self as? any ActorMachine.Type {
        report = try settling(report, running, starts: initial, maximumStates: maximumStates)
    }
    if let replying = Machine.self as? any ServiceMachine.Type {
        let temporal = try initial.first.map {
            Set(try $0.temporalProperties(checking: Set(Machine.Property.allCases)).keys.map(ClaimSelection<Machine>.name))
        } ?? []
        report = try serviceReplies(report, replying, starts: initial, temporal: temporal,
                                    observed: whole.serviceReplies?.answer, maximumStates: maximumStates)
    }
    return report
}

/// A temporal claim of a model whose service may answer with a reply that changes nothing is not judged: the
/// checker's weak fairness counts only a step that changes something, so it assumes the service sooner or later gives
/// a reply that does, which `@Service @Fair` does not promise (it promises a reply, not a good one).
private func serviceReplies<Running: ServiceMachine>(_ report: CheckReport, _: Running.Type, starts: [some StateMachine],
                                                     temporal: Set<String>, observed: Bool?,
                                                     maximumStates: Int) throws -> CheckReport {
    let affected = report.claims.filter { temporal.contains($0.key) && $0.value == .held }.keys.sorted()
    guard !affected.isEmpty else { return report }
    let machines = starts.compactMap { $0 as? Running }
    guard machines.count == starts.count else { return report }
    let stutters = try observed ?? Running._serviceAnswerMayChangeNothing(from: machines, maximumStates: maximumStates)
    guard stutters != false else { return report }
    var report = report
    for name in affected { report.claims[name] = .undetermined }
    if report.outcome == .held { report.outcome = .undetermined(affected[0]) }
    report.claimsNotJudged = "a service's reply may change nothing, and the check would assume a reply that does: "
        + affected.joined(separator: ", ")
    return report
}

/// The built-in claim's name, as a report gives it when the check could not decide it.
let settleClaimName = "every input leads to idle"

/// The built-in claim "every input leads to idle", for a model with an input whose claims hold: the running model's
/// inside steps stop after every input and at the start, and no run takes more steps than a running model allows.
/// A model that takes no input in any state it reaches has no `send` to hang, so a process of it may run for ever.
private func settling<Running: ActorMachine>(_ report: CheckReport, _: Running.Type, starts: [some StateMachine],
                                             maximumStates: Int) throws -> CheckReport {
    let machines = starts.compactMap { $0 as? Running }
    guard let first = machines.first, machines.count == starts.count else { return report }
    func trace(_ path: [(action: Running.Action?, machine: Running)], cycleStart: Int? = nil) throws -> CheckReport.Trace {
        CheckReport.Trace(steps: try path.map { try SearchTraces<Running>.step($0.action, $0.machine.snapshot, describedBy: first) },
                          cycleStart: cycleStart)
    }
    var report = report
    switch try Running._checkSettling(from: machines, maximumStates: maximumStates) {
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
    maximumStates: Int, recovering: Bool
) throws -> CheckReport {
    guard let first = initial.first else { throw ExplorationError.noInitialStates }
    if !recovering && Machine.wireQueueCapacity != nil { writeUnbuffered(ReportOutput.discovery, to: 1) }
    let storage = ReductionStorage.local
    let plan = try request.linkedSearch(initial: initial, maximumStates: maximumStates, recovery: recovering,
                                        storage: recovering ? nil : storage)
    if !recovering && Machine.wireQueueCapacity != nil { writeUnbuffered(ReportOutput.discovered, to: 1) }
    var exhausted = false
    func run(_ plan: LinkedSearch, recording: LinkedCapture<Machine>? = nil, unavailable: String? = nil) throws -> CheckReport {
        let search = try request.checkReport(initial: initial, maximumStates: maximumStates, plan: plan, capture: recording)
        if let observed = request.serviceReplies, case .exhausted = search.outcome,
           let coverage = search.context.traversal, coverage.identity == .fullSnapshot,
           coverage.stateComparison == .exact || coverage.fingerprintOmittedSnapshots == false,
           coverage.exclusions.initialStateCandidates == 0, coverage.exclusions.successorStateCandidates == 0,
           coverage.exclusions.actionCandidates == 0, coverage.exclusions.frozenCandidates == 0, !plan.reduced {
            observed.complete()
        }
        var report = try CheckReport(model: request.name, search: search, describedBy: first, claims: claims)
        if !plan.roles.isEmpty { report.linkedRoles = plan.roles }
        if case .exhausted = search.outcome, recording != nil { exhausted = true }
        report.reductionUnavailable = recording == nil ? unavailable : "search did not exhaust"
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
            try request.verifyLinkedWitness(on: first, property: property, turns: turns)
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
        if case .violated(let name) = report.outcome {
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
        if case .stopped = report.outcome {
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

/// Repeats the search and names each piece of the author's code before it runs. `#check` calls it inside a second
/// child, only after the first one crashed, so it is written to be plain rather than fast.
@_documentation(visibility: internal)
public func _runTracedCheckInChild<Machine: StateMachine>(
    named model: String, claims selection: [String], failing: [String], fairness: String?,
    maximumStates: Int, _ initialMachines: @escaping @Sendable () throws -> [Machine]
) -> Never {
    do {
        let claims = try ClaimSelection<Machine>(model: model, selection: selection, failing: failing)
        try tracedSearch(claims: claims, maximumStates: maximumStates, initialMachines)
        finishChild(.reported)
    } catch {
        finishChild(.failed, message: "\(model) could not be traced: \(error)")
    }
}

/// The claims of a check: the ones `claims:` names, by Swift name, or every claim of the model.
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
        let checked = selection.isEmpty ? Set(all) : try claims(selection).union(self.failing)
        self.checked = checked
        leftOut = all.filter { !checked.contains($0) }.map(Self.name).sorted()
    }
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
    /// The report of the checker's search: its outcome, its counts and the checker's own traces.
    /// `machine` is one of the check's machines: each describes the snapshot it is given the same way.
    init<Machine: StateMachine>(model: String, search: SwiftTLA.CheckReport<Machine>, describedBy machine: Machine,
                                claims selection: ClaimSelection<Machine>) throws {
        let name = ClaimSelection<Machine>.name
        let goals = Set(Machine.reachabilityProperties)
        var observations: [String: CheckVerdict.Claim] = [:]
        var named: [String: Machine.Property] = [:]
        for property in search.checking.properties {
            let observed = search.propertyResults[property]?.observed
            observations[name(property)] = CheckVerdict.claim(goal: goals.contains(property), observed: .init(observed))
            named[name(property)] = property
        }
        let claims: [String: ClaimResult] = observations.mapValues { claim in
            switch claim {
            case .reached: .reached
            case .notReached: .notReached
            case .held: .held
            case .violated: .violated
            case .undetermined: .undetermined
            }
        }
        let coverage = search.coverage
        let ordered = observations.sorted { $0.key < $1.key }
        let rankedClaims = ordered.map(\.value)
        let firstViolation = CheckVerdict.firstRank(.violated, in: rankedClaims)
        let firstUndetermined = CheckVerdict.firstRank(.undetermined, in: rankedClaims)
        let deadlock: CheckVerdict.Deadlock = switch search.deadlockResult {
        case nil: .notSelected
        case .some(let result): switch result.observed {
            case .satisfied: .absent
            case .violated: .present
            case nil: .undetermined
            }
        }
        let outcome: Outcome = switch CheckVerdict.chooseReport(firstViolation: firstViolation,
            firstUndetermined: firstUndetermined, deadlock: deadlock, stateLimit: coverage.stopReason == .stateLimit) {
        case .violated: .violated(ordered[firstViolation].key)
        case .deadlock: .stopped
        case .stateLimit: .stateLimitReached
        case .undeterminedClaim: .undetermined(ordered[firstUndetermined].key)
        case .undeterminedDeadlock: .undetermined("stopping")
        case .held: .held
        case .pending: preconditionFailure("Check verdict has not been decided")
        }
        let traces = SearchTraces(search: search, machine: machine)
        let trace: Trace? = switch outcome {
        case .violated(let claim): try named[claim].flatMap(traces.violation)
        case .stopped: try traces.stop()
        default: nil
        }
        var witnesses: [String: Trace] = [:]
        for (property, goal) in search.goals {
            if case .reached(let path, _) = goal { witnesses[name(property)] = try traces.trace(path) }
        }
        let traversal = coverage.context.traversal
        self.init(model: model, outcome: outcome, claims: claims, claimsLeftOut: selection.leftOut,
                  constraintsApplied: Machine.stateConstraintNames + Machine.actionConstraintNames,
                  fairnessAssumed: coverage.context.fairnessResolution == .resolved
                      ? coverage.context.traversalFairness.map(\.reportDescription) : [],
                  maximumStates: search.maximumStates,
                  distinctStates: traversal?.distinctStates, transitions: traversal?.retainedTransitions,
                  depth: traversal?.maximumLevel, trace: trace, witnesses: witnesses, copies: machine.copyBounds)
        if case .violated(let claim) = outcome, let property = named[claim] { violatedId = try traces.violatedId(property) }
        if coverage.searchIdentity == .view, coverage.stateComparison == .fingerprint64, let states = distinctStates {
            viewFingerprintCollisionOdds = NativeStateComparison.fingerprintCollisionEstimate(storedIdentities: states)
        }
    }
}

/// The traces of the checker's own search: its counterexample, its graph's shortest paths and its fair cycles. The
/// check does not search again for them.
struct SearchTraces<Machine: StateMachine> {
    typealias Path = [(action: Machine.Action?, state: Machine.Snapshot)]

    let search: SwiftTLA.CheckReport<Machine>
    /// A machine of the check, which describes each snapshot it is given.
    let machine: Machine

    /// The steps to a state where `property` fails: the counterexample the search stopped at, or the shortest path
    /// in its graph to such a state, or the failing behavior of a temporal claim.
    func violation(_ property: Machine.Property) throws -> CheckReport.Trace? {
        switch search.outcome {
        case .counterexample(let witness) where witness.violations.contains(.invariant(property)):
            return try trace(witness.trace)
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
                    return try trace(path, cycleStart: lasso.prefix.count - 1, untaken: untaken)
                }
                if let prefix = analysis.safetyPrefix, let start = prefix.states.first {
                    let path: Path = [(action: nil, state: start)]
                        + zip(prefix.actions, prefix.states.dropFirst()).map { (action: $0.0, state: $0.1) }
                    return try trace(path)
                }
                return nil
            }
            let failing = graph.safetyViolations.filter { $0.value.contains(.invariant(property)) }.keys
            return try shortest(Array(failing), in: graph)
        case .counterexample, .incomplete:
            return nil
        }
    }

    /// For a claim made once for each id, the id whose promise the search found broken.
    func violatedId(_ property: Machine.Property) throws -> String? {
        guard case .exhausted(let graph) = search.outcome, let position = graph.temporalResults[property]?.conjunct,
              let ids = try machine.temporalPropertyIds(checking: [property])[property], ids.indices.contains(position)
        else { return nil }
        return ids[position]
    }

    /// The steps to a reached state where no step is possible.
    func stop() throws -> CheckReport.Trace? {
        switch search.outcome {
        case .counterexample(let witness) where witness.violations.contains(.deadlock):
            return try trace(witness.trace)
        case .exhausted(let graph):
            return try shortest(Array(graph.deadlockedStates), in: graph)
        case .counterexample, .incomplete:
            return nil
        }
    }

    /// The shortest of the graph's paths to `states`; of two as long, the one whose text sorts first.
    private func shortest(_ states: [Machine.Snapshot], in graph: ReachabilityGraph<Machine>) throws -> CheckReport.Trace? {
        let traces = try states.map { try trace(graph.trace(to: $0)) }
        return traces.min { first, second in
            let needsText = WitnessSelection.needsTextComparison(candidateLength: first.steps.count, incumbentLength: second.steps.count)
            let earlier = needsText && CheckReportText.steps(first, verbose: true).joined() < CheckReportText.steps(second, verbose: true).joined()
            return WitnessSelection.prefersLengthThenOrder(candidateLength: first.steps.count,
                incumbentLength: second.steps.count, candidateEarlier: earlier)
        }
    }

    func trace(_ path: Path, cycleStart: Int? = nil, untaken: UntakenCycleActions? = nil) throws -> CheckReport.Trace {
        try Self.trace(path, cycleStart: cycleStart, untaken: untaken, describedBy: machine)
    }

    /// The steps of `path`, each state described by `machine`.
    static func trace(_ path: Path, cycleStart: Int? = nil, untaken: UntakenCycleActions? = nil,
                      describedBy machine: Machine) throws -> CheckReport.Trace {
        var previous: Machine.Snapshot?
        let steps = try path.map { entry in
            defer { previous = entry.state }
            let turn = try machine._recordedTurn(entry.action, from: previous, to: entry.state)
            return try Self.step(entry.action, entry.state, describedBy: machine, turn: turn)
        }
        return CheckReport.Trace(steps: steps, cycleStart: cycleStart, alwaysPossible: untaken?.alwaysPossible ?? [],
                                 repeatedlyPossible: untaken?.repeatedlyPossible ?? [])
    }

    static func step(_ action: Machine.Action?, _ state: Machine.Snapshot, describedBy machine: Machine,
                     turn: RecordedTurn? = nil) throws
        -> CheckReport.Step {
        let call = action.map { _reportValue($0) }
        let fields = try machine.describeFieldsForReport(state)
        return CheckReport.Step(action: call, arguments: call.map(ActionText.arguments) ?? [:],
                                state: Dictionary(fields.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first }), turn: turn)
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

/// A breadth-first search through the machine's public step API, one action at a time, that writes a `TraceEvent`
/// before each call into the author's code. It runs only after the checker's own child crashed: the checker steps all
/// actions of a state in one generated call, so it has no point between actions where a line could be written; this
/// search makes that point without a hook in the product. It runs the same generated step bodies as the check and
/// evaluates the same selected claims, but it decides nothing: its only job is to be the last thing written when the
/// process dies.
private func tracedSearch<Machine: StateMachine>(
    claims: ClaimSelection<Machine>, maximumStates: Int, _ initialMachines: () throws -> [Machine]
) throws {
    var setup = CheckSetup(claims: claims.checked.map(ClaimSelection<Machine>.name).sorted(), claimsLeftOut: claims.leftOut,
                           constraints: Machine.stateConstraintNames + Machine.actionConstraintNames, fairness: nil)
    try TraceEvent.setup(setup.json()).write()
    TraceEvent.initial.write()
    let starts = try initialMachines()
    guard let first = starts.first else { return }
    setup.fairness = try first.fairnessConditions().map { SwiftTLA.CheckReport<Machine>.FairnessScope($0).reportDescription }
    try TraceEvent.setup(setup.json()).write()
    let invariants = Set(Machine.invariantProperties).intersection(claims.checked)
    let goals = Set(Machine.reachabilityProperties).intersection(claims.checked)
    var registers = try first.initialCheckingRegisters()
    var ids: [Machine.Snapshot: Int] = [:]
    var queue: [(machine: Machine, id: Int, level: Int)] = []
    func admit(_ machine: Machine, parent: Int?, action: Machine.Action?, level: Int) throws {
        guard ids[machine.snapshot] == nil, ids.count < maximumStates else { return }
        let id = ids.count
        ids[machine.snapshot] = id
        let step = try SearchTraces<Machine>.step(action, machine.snapshot, describedBy: first)
        try TraceEvent.state(id: id, parent: parent, step: TraceEvent.json(step)).write()
        queue.append((machine, id, level))
    }
    for start in starts { try admit(start, parent: nil, action: nil, level: 1) }
    var next = 0
    while next < queue.count {
        let (machine, id, level) = queue[next]
        next += 1
        TraceEvent.properties(id: id).write()
        _ = try machine.violatedInvariants(checking: invariants, atLevel: level)
        _ = try machine.matchedReachabilityProperties(checking: goals)
        guard try machine.satisfiesStateConstraint() else { continue }
        for action in try machine.actionCandidates() {
            TraceEvent.step(id: id, action: _reportValue(action)).write()
            var context = CheckingContext(registers: registers, observations: nil, level: level)
            var successors: [Machine] = []
            _ = try machine.visitSuccessors(for: action, checking: &context) { successor in
                successors.append(successor)
                return true
            }
            for successor in successors {
                if Machine.hasActionConstraint {
                    TraceEvent.actionConstraint(id: id, action: _reportValue(action)).write()
                }
                guard try machine.satisfiesActionConstraint(to: successor, checking: &context) else { continue }
                try admit(successor, parent: id, action: action, level: level + 1)
            }
            registers = context.registers
        }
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
        try TraceEvent.setup(CheckSetup(claims: names, claimsLeftOut: [], constraints: [], fairness: nil).json()).write()
        let evaluation = try AssumptionPrints.$willEvaluate.withValue({ TraceEvent.assumption($0).write() }) {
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

/// What the traced child knows of the check before it searches: the claims it checks and leaves out, the constraints,
/// and the fairness once the starting states are built.
struct CheckSetup: Codable, Equatable {
    var claims: [String]
    var claimsLeftOut: [String]
    var constraints: [String]
    var fairness: [String]?

    func json() throws -> String { try TraceEvent.json(self) }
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
