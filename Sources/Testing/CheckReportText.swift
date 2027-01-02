import Foundation
import SwiftTLA

/// The text of a `CheckReport`: the report's `description` and the issue `#check` records.
///
/// The outcome comes first, then what was checked under which limits, what the search reached, where a crash stopped
/// the process, and the steps to the finding. A trace shows its starting state whole and then, at each step, only the
/// fields the step changed, as `name: old → new`. `verbose` shows every field of every state instead.
enum CheckReportText {
    static func render(_ report: CheckReport, verbose: Bool) -> String {
        var sections = [headline(report)]
        sections.append(lines("Checked", [
            "Claims: " + list(report.claimsChecked.map { "\($0) \(text(report.claims[$0] ?? .undetermined))" }),
            "Left out: " + list(report.claimsLeftOut),
            "Constraints: " + list(report.constraintsApplied),
            "Fairness: " + (report.fairnessAssumed.map(list) ?? "not known: the check crashed before the search began"),
            "State limit: \(report.maximumStates)"
        ] + (report.bounds.isEmpty ? [] : ["Bounded: " + list(report.bounds)])
          + (report.recovery.map { ["Searched concrete states: " + $0.reason.rawValue] } ?? [])))
        if let roles = report.linkedRoles {
            let descriptions = roles.map { role in
                var scope = "\(role.name) · \(role.states) local states · \(role.edges) interactions"
                if !role.dependencies.isEmpty { scope += " · using " + list(role.dependencies) }
                if !role.producers.isEmpty { scope += " · from " + list(role.producers) }
                if let handler = role.handler { scope += " · to " + handler }
                scope += role.capacity == role.outboxCapacity
                    ? " · capacity \(role.capacity)"
                    : " · inbox \(role.capacity), outbox \(role.outboxCapacity)"
                if let reason = role.fallback { return "\(scope) · concrete (\(reason))" }
                let cached = role.reduction?.loaded == true ? ", loaded from cache" : ""
                return "\(scope) · \(role.classes) validated classes\(cached)"
            }
            sections.append(lines("Linked members", descriptions))
        }
        if let searches = report.swappedSearches {
            var reached = searches.map { search in
                let kept = search.fixed.isEmpty ? "" : ", keeping " + list(search.fixed)
                let counts = search.states.map { states in
                    "\(states) states, one for each family of swapped states · \(search.transitions ?? 0) transitions"
                        + " · depth \(search.depth ?? 0)"
                } ?? "not counted"
                let limit = search.reachedLimit ? " · reached the state limit" : ""
                return "Swapping " + list(search.swapped) + kept + ": " + counts + limit + " · for " + list(search.claims)
            }
            reached.append("Every claim above is unchanged by these swaps, so each result covers every state.")
            sections.append(lines("Reached with swaps", reached))
        }
        if report.swappedSearches != nil, report.distinctStates == nil, report.exploredKeys == nil {
            // Every claim was searched with swaps.
        } else if let keys = report.exploredKeys, let transitions = report.transitions, let depth = report.depth {
            var reached = ["Explored keys: \(keys), each a class of equivalent linked states, not a count of reached states",
                           "Transitions: \(transitions)", "Depth: \(depth)"]
            if report.replayedLinkedWitnesses == true { reached.append("Witnesses replayed on the concrete model") }
            if let longest = report.longestRun { reached.append("Longest run after an input: \(longest) inside steps") }
            if let reason = report.idleNotJudged { reached.append("Every input leads to idle: not judged, \(reason)") }
            sections.append(lines("Reached", reached))
        } else if let states = report.distinctStates, let transitions = report.transitions, let depth = report.depth {
            var reached = ["Distinct states: \(states)", "Transitions: \(transitions)", "Depth: \(depth)"]
            if let odds = report.viewFingerprintCollisionOdds {
                reached.append("VIEW fingerprints: about " + String(format: "%.1e", odds) + " chance that two of the \(states) "
                    + "states' 64-bit fingerprints are equal, which would merge two different VIEW values")
            }
            if let longest = report.longestRun { reached.append("Longest run after an input: \(longest) inside steps") }
            if let reason = report.idleNotJudged { reached.append("Every input leads to idle: not judged, \(reason)") }
            sections.append(lines("Reached", reached))
        } else {
            sections.append(lines("Reached", ["Not counted: the check crashed before the search finished"]))
        }
        if let reason = report.swapsUnavailable { sections.append(lines("Searched without swaps", [reason])) }
        if let actions = report.untranslatedActions, !actions.isEmpty {
            var untranslated = [
                "Ran as compiled Swift, not translated to TLA+: " + list(actions),
                "The purity scan checked that they reach only Swift whose source it walked or that is on its approved list",
                "TLC does not check what these actions write: it trusts the results this check recorded. It checks the "
                    + "search, the claims and the guards"
            ]
            if let reason = report.untranslatedTableIncomplete {
                untranslated.append("The results table TLC reads is incomplete: " + reason)
            }
            untranslated.append("The purity scan let them use Sets and Dictionaries only in ways that don't depend on order")
            if let runs = report.untranslatedRuns {
                untranslated.append("Sampled, not proven: \(runs) runs with fresh hash seeds gave the same results")
            }
            sections.append(lines("Untranslated Swift", untranslated))
        }
        if case .crashed(let crash) = report.outcome {
            var crashLines = ["While running: " + (crash.during ?? "not known: no complete site from the check")]
            if let message = crash.message { crashLines.append("Swift said: " + message) }
            if let file = crash.file { crashLines.append("At: " + file + (crash.line.map { ":\($0)" } ?? "")) }
            crashLines.append("Signal: " + crash.signal)
            sections.append(lines("Crash", crashLines))
        }
        if let trace = report.trace {
            sections.append(lines("Trace", steps(trace, verbose: verbose)))
        }
        for name in report.witnesses.keys.sorted() {
            if let witness = report.witnesses[name] {
                sections.append(lines("Witness: \(name) is reached", steps(witness, verbose: verbose)))
            }
        }
        return sections.joined(separator: "\n\n")
    }

    static func headline(_ report: CheckReport) -> String {
        let model = report.model
        switch report.outcome {
        case .held:
            guard report.bounds.isEmpty else {
                return "\(model) held, bounded: \(list(report.bounds)). Every checked claim holds within the bound."
            }
            return "\(model) held: every checked claim holds."
        case .violated(let claim):
            return "\(model) violated \(claim)" + (report.violatedId.map { "[\($0)]" } ?? "") + "."
        case .stopped:
            return "\(model) stopped: the search reached a state where a process has not finished and no step is possible."
        case .neverIdle:
            return "\(model) never goes idle: after the steps below, its inside steps can repeat for ever, so a send "
                + "there may never return."
        case .runsPastGuard(let steps, let limit):
            return "\(model) runs too long: after the steps below, one run takes \(steps) inside steps, and a running "
                + "model may stop a run once it has taken \(limit)."
        case .crashed(let crash):
            let place = crash.during.map { " in " + $0 } ?? ""
            return "\(model) crashed\(place)" + (crash.message.map { ": " + $0 } ?? "") + "."
        case .stateLimitReached:
            return "\(model) did not finish: the search reached its limit of \(report.maximumStates) states."
        case .undetermined(let claim):
            return "\(model) left \(claim) undetermined: the checker could not decide it."
        }
    }

    /// One numbered line for each state of the trace: `0. start: …`, then `1. action: changes`.
    static func steps(_ trace: CheckReport.Trace, verbose: Bool) -> [String] {
        var result: [String] = []
        var previous: [String: String]?
        for (index, step) in trace.steps.enumerated() {
            let fields: String
            if let previous, !verbose {
                fields = changes(from: previous, to: step.state)
            } else {
                fields = whole(step.state)
            }
            // A step without an action inside a trace is a step where the state stays, in a cycle that stutters.
            let moves = step.turn?.events.moves.map(move) ?? []
            let label = moves.isEmpty ? step.action ?? (index == 0 ? "start" : "the state stays") : moves.joined(separator: " → ")
            var line = "\(index). \(label): \(fields)"
            if index == trace.cycleStart { line += "  ← the cycle starts here" }
            result.append(line)
            // `first` on a Set names no first member: the check tried each, and this step took this one.
            if let choice = step.choice {
                for (position, label) in choice.labels.sorted(by: { $0.key < $1.key }) where choice.values.indices.contains(position) {
                    result.append("   `\(label)` picked \(choice.values[position].description)")
                }
            }
            if let events = step.turn?.events {
                for item in events.delivered { result.append("   delivered " + message(item)) }
                for item in events.queued { result.append("   queued " + message(item)) }
                result.append("   in flight: " + (events.pending.isEmpty ? "none" : events.pending.map(message).joined(separator: ", ")))
            }
            previous = step.state
        }
        if let start = trace.cycleStart, trace.steps.count > start + 1 {
            let stays = trace.steps[(start + 1)...].allSatisfy { $0.action == nil && ($0.turn?.events.moves.isEmpty ?? true) }
            result.append(stays
                ? "From state \(start) on, nothing happens: the state stays as it is forever."
                : "The last step returns to state \(start); steps \(start + 1) to \(trace.steps.count - 1) repeat forever.")
            result += trace.alwaysPossible.map {
                "`\($0)` stays possible here and is never taken. If it is sure to happen, mark it `@Fair`."
            } + trace.repeatedlyPossible.map {
                "`\($0)` is possible again and again here and is never taken. If it is sure to happen, mark it `@Fair(.strong)`."
            }
        }
        return result
    }

    private static func move(_ step: RecordedTurn.Move) -> String {
        let label = step.kind == .delivery ? "deliver to " : step.kind == .handler ? "handle " : ""
        let site = step.location.map { " (\($0))" } ?? ""
        let source = step.output.map { " for " + message($0) } ?? ""
        return label + step.path + "." + step.action + site + source
    }

    private static func message(_ item: RecordedTurn.Message) -> String {
        "\(item.sender).\(item.text) → \(item.receiver)"
    }

    static func whole(_ state: [String: String]) -> String {
        state.isEmpty ? "no fields" : state.keys.sorted().map { "\($0): \(state[$0] ?? "")" }.joined(separator: ", ")
    }

    static func changes(from before: [String: String], to after: [String: String]) -> String {
        let changed = Set(before.keys).union(after.keys).sorted().compactMap { name -> String? in
            switch (before[name], after[name]) {
            case (let old?, let new?) where old != new: "\(name): \(old) → \(new)"
            case (nil, let new?): "\(name): \(new)"
            case (_?, nil): "\(name): gone"
            default: nil
            }
        }
        return changed.isEmpty ? "no field changed" : changed.joined(separator: ", ")
    }

    static func text(_ result: CheckReport.ClaimResult) -> String {
        switch result {
        case .held: "held"
        case .violated: "violated"
        case .reached: "reached"
        case .notReached: "not reached"
        case .undetermined: "undetermined"
        }
    }

    private static func list(_ names: [String]) -> String { names.isEmpty ? "none" : names.joined(separator: ", ") }

    private static func lines(_ title: String, _ body: [String]) -> String {
        ([title] + body.map { "  " + $0 }).joined(separator: "\n")
    }
}
