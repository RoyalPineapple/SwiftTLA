import SwiftTLA

/// Checks a model with the composed Checker (`ComposedCheck`), writes its `CheckReport` and ends the child, as
/// `_runCheckInChild` does with today's checker. `#check` does not call it yet: it stands beside today's entry until
/// every report matches.
///
/// [dent] Swaps, linked reduction and recovery are not run: the composed Checker searches the concrete model alone.
package func _runComposedCheckInChild<Machine: StateMachine>(
    named model: String, claims selection: [String], failing: [String], fairness: String?, maximumStates: Int,
    _ initialMachines: @escaping @Sendable () throws -> [Machine]
) -> Never {
    do {
        let report = try composedCheckReport(named: model, claims: selection, failing: failing, fairness: fairness,
                                             maximumStates: maximumStates, initialMachines)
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

/// The composed Checker's report of a model, with `#check`'s arguments.
package func composedCheckReport<Machine: StateMachine>(
    named model: String, claims selection: [String], failing: [String], fairness: String?, maximumStates: Int,
    _ initialMachines: @escaping @Sendable () throws -> [Machine]
) throws -> CheckReport {
    let claims = try ClaimSelection<Machine>(model: model, selection: selection, failing: failing)
    try PropertySelectionError.check(fairness, of: model, kind: "@Fairness group", among: Machine._fairnessGroupNames)
    let request = CheckRequest<Machine>(model, checking: claims.checked, expectingViolations: claims.failing,
        deadlock: Machine._checksStopping ? .satisfied : nil, fairness: fairness,
        starts: { _ in .init(states: try initialMachines(), failures: []) })
    let initial = try request.initialMachines()
    guard let first = initial.first else { throw ExplorationError.noInitialStates }
    let promises = try request.fairnessConditions(on: first)
    let run = try ComposedCheck(initial, properties: claims.checked, budget: maximumStates,
                                checkDeadlock: Machine._checksStopping, fairness: promises)
    return try CheckReport(model: model, composed: run, describedBy: first, claims: claims,
                           checkDeadlock: Machine._checksStopping, fairness: promises, maximumStates: maximumStates)
}

extension CheckReport {
    /// The report of a composed run, in the words today's checker's report uses.
    init<Machine: StateMachine>(model: String, composed run: ComposedCheck<MachineSide<Machine>>, describedBy machine: Machine,
                                claims selection: ClaimSelection<Machine>, checkDeadlock: Bool,
                                fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
                                maximumStates: Int) throws {
        let name = ClaimSelection<Machine>.name
        let searchedAll = run.goals?.searchedAll ?? false
        let goals = Machine.reachabilityProperties
        let invariants = Set(Machine.invariantProperties)
        var claims: [String: ClaimResult] = [:]
        for property in selection.checked {
            let result: ClaimResult
            if let status = run.temporal[property] {
                result = status == .satisfied ? .held : status == .violated ? .violated : .undetermined
            } else if let goal = goals.firstIndex(of: property), let report = run.goals {
                result = report.reached.members[goal] ? .reached : report.searchedAll ? .notReached : .undetermined
            } else if invariants.contains(property) {
                result = run.broken.contains(property) ? .violated : searchedAll ? .held : .undetermined
            } else {
                result = .undetermined
            }
            claims[name(property)] = result
        }
        func trace(_ steps: [(move: Machine.Action?, state: Machine)], cycleStart: Int? = nil) throws -> Trace {
            try SearchTraces<Machine>.trace(steps.map { (action: $0.move, state: $0.state.snapshot) }, cycleStart: cycleStart,
                                            describedBy: machine)
        }
        let ordered = claims.sorted { $0.key < $1.key }
        let outcome: Outcome
        var found: Trace?
        switch run.verdict {
        case "broken":
            // The lead finding is today's first: its broken invariants, the first by name.
            let lead = run.findings!.lead
            outcome = .violated(run.violated.map(name).min()!)
            found = try trace(run.steps(run.findingPaths[lead]!, then: run.findingArrivals[lead - 1]))
        case "deadlock":
            outcome = .stopped
            found = try trace(run.steps(run.stopPaths[run.findings!.leadStop]!))
        case "temporal broken":
            let broken = run.temporal.filter { $0.value == .violated }.keys.sorted { name($0) < name($1) }
            outcome = .violated(name(broken[0]))
            if let behavior = run.temporalTraces[broken[0]] {
                found = try trace(run.steps(behavior.path + behavior.loop), cycleStart: behavior.path.count - 1)
            }
        case "holds":
            outcome = .held
        case "undecided":
            let deadlock: CheckVerdict.Deadlock = !checkDeadlock ? .notSelected
                : (run.findings?.stop ?? 0) != 0 ? .present : searchedAll ? .absent : .undetermined
            let undetermined = ordered.firstIndex { $0.value == .undetermined } ?? -1
            outcome = switch CheckVerdict.chooseReport(firstViolation: -1, firstUndetermined: undetermined,
                                                       deadlock: deadlock, stateLimit: !searchedAll) {
            case .deadlock: .stopped
            case .stateLimit: .stateLimitReached
            case .undeterminedClaim: .undetermined(ordered[undetermined].key)
            case .undeterminedDeadlock: .undetermined("stopping")
            case .held, .violated, .pending: preconditionFailure("an undecided run decided")
            }
        default:
            throw ComposedCheckUnavailable(reason: "the composed Checker ended with \(run.verdict ?? "no verdict")")
        }
        var witnesses: [String: Trace] = [:]
        for (property, witness) in run.goalWitnesses where selection.checked.contains(property) {
            witnesses[name(property)] = try trace(run.steps(witness.path, then: witness.arrival))
        }
        let assumed = fairness.map { SwiftTLA.CheckReport<Machine>.FairnessScope($0).reportDescription }
        self.init(model: model, outcome: outcome, claims: claims, claimsLeftOut: selection.leftOut,
                  constraintsApplied: Machine.stateConstraintNames + Machine.actionConstraintNames,
                  fairnessAssumed: assumed,
                  maximumStates: maximumStates, distinctStates: run.stored.count, transitions: run.edges,
                  depth: run.levels.max() ?? 0, trace: found, witnesses: witnesses, copies: machine.copyBounds)
    }
}

struct ComposedCheckUnavailable: Error, CustomStringConvertible {
    let reason: String
    var description: String { reason }
}
