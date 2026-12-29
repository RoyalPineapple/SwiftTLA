import SwiftTLA

/// A check that swaps values the compiler proved the model treats alike.
///
/// The claims are searched with swaps, one search for each set of claims that keep the same values in place. When a
/// claim needs a search without swaps (a claim over whole behaviors, or one that tells the values apart), the check
/// makes that one search for every claim instead, so swapping never adds a search. Every search stops at the first
/// violation, and no search runs after it. The report puts the searches together and names each.
struct SwappedCheck<Machine: StateMachine> {
    let initial: [Machine]
    let claims: ClaimSelection<Machine>
    let maximumStates: Int
    let plan: ValueSymmetryPlan<Machine.Property>
    let request: (ClaimSelection<Machine>, _ stopping: Bool) -> CheckRequest<Machine>
    /// Why the searches with swaps could not stand, once `report` has run.
    private(set) var unavailable: String?

    /// Nil when no checked claim can be searched with swaps, or when some claim needs a search without swaps.
    init?(initial: [Machine], claims: ClaimSelection<Machine>, maximumStates: Int,
          request: @escaping (ClaimSelection<Machine>, _ stopping: Bool) -> CheckRequest<Machine>) throws {
        guard let first = initial.first else { return nil }
        let safety = Set(Machine.invariantProperties + Machine.reachabilityProperties)
        guard let plan = ValueSymmetryPlan(try first._valueSymmetryFacts(), checking: claims.checked, safety: safety),
              plan.unswapped.isEmpty
        else { return nil }
        self.initial = initial
        self.claims = claims
        self.maximumStates = maximumStates
        self.plan = plan
        self.request = request
    }

    /// The report of every search, or nil when a `#choose` had two values to pick from during a search with swaps:
    /// its pick follows the order of the values, which a swap changes, so the check must search without swaps.
    mutating func report(runs: inout RunEvidence<Machine>?) throws -> CheckReport? {
        guard let first = initial.first else { throw ExplorationError.noInitialStates }
        var parts: [CheckReport] = []
        var searches: [CheckReport.SwappedSearch] = []
        for (position, search) in plan.searches.enumerated() {
            let selection = claims.only(search.claims)
            let scenario = request(selection, position == 0)
            let (result, ambiguous) = try ChoiceAmbiguity.watching {
                try TurnReceipt.recording {
                    try scenario.checkReport(initial: initial, maximumStates: maximumStates, swapping: search.group)
                }
            }
            if ambiguous {
                unavailable = "a #choose had more than one value to pick from, and its pick follows the order of the values"
                return nil
            }
            if let coverage = result.runs {
                if runs == nil { runs = coverage } else { runs?.include(coverage) }
            }
            let part = try CheckReport(model: scenario.name, search: result, describedBy: first, claims: selection)
            parts.append(part)
            searches.append(.init(claims: part.claimsChecked, swapped: search.swapped.map(\.reportText),
                                  fixed: search.fixed.map(\.reportText), states: part.distinctStates,
                                  transitions: part.transitions, depth: part.depth,
                                  reachedLimit: part.outcome == .stateLimitReached))
            if case .violated = part.outcome {
                // The claims of the searches not run are not decided.
                let undecided = plan.searches.dropFirst(position + 1)
                    .flatMap { later in claims.only(later.claims).checked.map(ClaimSelection<Machine>.name) }
                return .merging(parts, searches: searches, undecided: undecided)
            }
        }
        return .merging(parts, searches: searches)
    }
}

extension TLAValue {
    /// A swapped value as a report names it: a case's text without quotes.
    fileprivate var reportText: String {
        switch self {
        case .string(let text), .constant(let text): text
        default: description
        }
    }
}

extension CheckReport {
    /// One report of a check made of searches with swaps. The outcome is the most serious of the searches' outcomes,
    /// with its trace.
    /// `undecided` names the claims of the searches the check did not make.
    static func merging(_ parts: [CheckReport], searches: [SwappedSearch], undecided: [String] = []) -> CheckReport {
        let first = parts[0]
        var claims: [String: ClaimResult] = Dictionary(uniqueKeysWithValues: undecided.map { ($0, .undetermined) })
        var witnesses: [String: Trace] = [:]
        for part in parts {
            // Each claim is in one search only, so no two parts decide the same claim.
            claims.merge(part.claims) { _, found in found }
            witnesses.merge(part.witnesses) { first, _ in first }
        }
        func rank(_ outcome: Outcome) -> Int {
            switch outcome {
            case .crashed: 0
            case .violated: 1
            case .stopped, .neverIdle, .runsPastGuard: 2
            case .stateLimitReached: 3
            case .undetermined: 4
            case .held: 5
            }
        }
        // Of two violations, the claim first by name decides, as in one search.
        let deciding = parts.min { left, right in
            let (l, r) = (rank(left.outcome), rank(right.outcome))
            if l != r { return l < r }
            if case .violated(let a) = left.outcome, case .violated(let b) = right.outcome { return a < b }
            return false
        }!
        var report = CheckReport(model: first.model, outcome: deciding.outcome, claims: claims,
                                 claimsLeftOut: first.claimsLeftOut, constraintsApplied: first.constraintsApplied,
                                 fairnessAssumed: first.fairnessAssumed, maximumStates: first.maximumStates,
                                 distinctStates: nil, transitions: nil, depth: nil,
                                 trace: deciding.trace, witnesses: witnesses, copies: first.copies)
        report.violatedId = deciding.violatedId
        report.swappedSearches = searches
        return report
    }
}
