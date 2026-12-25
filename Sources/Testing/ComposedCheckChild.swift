import SwiftTLA

/// Checks a model whose process steps call or read an `@Owned` member through the composed Checker over the composer
/// (`LinkedCheck`), which runs each step in place on the author's struct, writes the `CheckReport` and ends the child.
/// What the run does not judge yet stays out of the verdict: temporal claims are undetermined, and idle is not judged.
func runComposedCheck<Machine>(
    _: Machine.Type, named model: String, claims selection: [String], fairness: String?, maximumStates: Int,
    refusal: String, _ initialMachines: () throws -> [Any]
) -> Never where Machine: _LinkedChecked {
    do {
        // [dent] `claims:` and `fairness:` narrow a search the composed run does not narrow yet.
        guard selection.isEmpty, fairness == nil, let initial = try initialMachines() as? [Machine],
              let check = try Machine._linkedCheck(initial, maximumStates: maximumStates) else {
            finishChild(.failed, message: refusal)
        }
        try writeUnbuffered(ReportOutput.text(composedReport(check, model: model, maximumStates: maximumStates)), to: 1)
        finishChild(.reported)
    } catch {
        finishChild(.failed, message: "\(model) could not be checked: \(error)")
    }
}

/// The report of a composed run, in `#check`'s words. A claim is named as `#check` names it: `inStep`, `lamp.lit`.
func composedReport(_ check: LinkedCheck, model: String, maximumStates: Int) throws -> CheckReport {
    func swiftName(_ name: String) -> String { String(name.split(separator: ".", maxSplits: 1).last ?? Substring(name)) }
    let temporal = Set(check.temporalNotJudged)
    var claims: [String: CheckReport.ClaimResult] = [:]
    let finished: Bool
    let outcome: CheckReport.Outcome
    switch check.ending {
    case .holds:
        finished = true
        // A temporal claim the run did not judge keeps the check from holding.
        outcome = temporal.isEmpty ? .held : .undetermined(swiftName(temporal.sorted()[0]))
    case .broken:
        finished = false
        outcome = .violated(swiftName(check.broken.sorted().first ?? "?"))
    case .stopped:
        finished = false
        outcome = .stopped
    case .stateLimit:
        finished = false
        outcome = .stateLimitReached
    case .assumptionFails:
        throw ComposedCheckUnavailable(reason: "an @Assumption of \(model) does not hold of its start")
    case .checkerBug:
        throw ComposedCheckUnavailable(reason: "the composed Checker contradicted itself on \(model)")
    }
    for claim in check.claims where claim.kind != .constraint && claim.kind != .actionConstraint && claim.kind != .assumption {
        let name = swiftName(claim.name)
        if temporal.contains(claim.name) {
            claims[name] = .undetermined
        } else if claim.kind == .reachable {
            claims[name] = finished ? (check.reached(claim.name) ? .reached : .notReached) : .undetermined
        } else if check.broken.contains(claim.name) {
            claims[name] = .violated
        } else {
            claims[name] = finished ? .held : .undetermined
        }
    }
    let trace = check.trace.isEmpty ? nil : CheckReport.Trace(steps: check.trace.indices.map { index in
        let state = check.trace[index]
        return CheckReport.Step(action: index == 0 ? nil : check.move(from: check.trace[index - 1], to: state),
                                arguments: [:], state: Dictionary(check.fields(state).map { ($0.name, $0.value) },
                                                                  uniquingKeysWith: { first, _ in first }))
    })
    var report = CheckReport(
        model: model, outcome: outcome, claims: claims, claimsLeftOut: [], constraintsApplied:
            check.claims.filter { $0.kind == .constraint || $0.kind == .actionConstraint }.map { swiftName($0.name) },
        fairnessAssumed: nil, maximumStates: maximumStates, distinctStates: check.stateCount,
        transitions: check.edgeCount, depth: nil, trace: trace, witnesses: [:])
    report.idleNotJudged = "the composed Checker does not judge yet whether every input leads to idle"
    if !temporal.isEmpty {
        report.claimsNotJudged = "the composed Checker does not judge temporal claims yet: "
            + temporal.map(swiftName).sorted().joined(separator: ", ")
    }
    return report
}

struct ComposedCheckUnavailable: Error, CustomStringConvertible {
    let reason: String
    var description: String { reason }
}
