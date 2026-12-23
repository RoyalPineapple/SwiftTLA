import SwiftTLA

/// A check that swaps values the compiler proved the model treats alike.
///
/// The claims that every swap leaves unchanged are searched with swaps, one search for each set of claims that keep
/// the same values in place. Every other claim (a claim over whole behaviors, or one that tells the values apart) is
/// searched without swaps, as a check always did. The report puts the searches together and names each.
struct SwappedCheck<Machine: StateMachine> {
    let initial: [Machine]
    let claims: ClaimSelection<Machine>
    let maximumStates: Int
    let plan: ValueSymmetryPlan<Machine.Property>
    let request: (ClaimSelection<Machine>, _ stopping: Bool) -> CheckRequest<Machine>
    /// Why the searches with swaps could not stand, once `report` has run.
    private(set) var unavailable: String?

    /// Nil when no checked claim can be searched with swaps.
    init?(initial: [Machine], claims: ClaimSelection<Machine>, maximumStates: Int,
          request: @escaping (ClaimSelection<Machine>, _ stopping: Bool) -> CheckRequest<Machine>) throws {
        guard let first = initial.first else { return nil }
        let safety = Set(Machine.invariantProperties + Machine.reachabilityProperties)
        guard let plan = ValueSymmetryPlan(try first._valueSymmetryFacts(), checking: claims.checked, safety: safety)
        else { return nil }
        self.initial = initial
        self.claims = claims
        self.maximumStates = maximumStates
        self.plan = plan
        self.request = request
    }

    /// The report of every search, or nil when a `#choose` had two values to pick from during a search with swaps:
    /// its pick follows the order of the values, which a swap changes, so the check must search without swaps.
    /// `rest` searches without swaps the claims no swap leaves unchanged.
    mutating func report(rest: (ClaimSelection<Machine>, _ stopping: Bool) throws -> CheckReport) throws -> CheckReport? {
        guard let first = initial.first else { throw ExplorationError.noInitialStates }
        var parts: [CheckReport] = []
        var searches: [CheckReport.SwappedSearch] = []
        for (position, search) in plan.searches.enumerated() {
            let selection = claims.only(search.claims)
            let scenario = request(selection, position == 0)
            let (result, ambiguous) = try ChoiceAmbiguity.watching {
                try scenario.checkReport(initial: initial, maximumStates: maximumStates, swapping: search.group)
            }
            if ambiguous {
                unavailable = "a #choose had more than one value to pick from, and its pick follows the order of the values"
                return nil
            }
            let part = try CheckReport(model: scenario.name, search: result, describedBy: first, claims: selection)
            parts.append(part)
            searches.append(.init(claims: part.claimsChecked, swapped: search.swapped.map(\.reportText),
                                  fixed: search.fixed.map(\.reportText), states: part.distinctStates,
                                  transitions: part.transitions, depth: part.depth,
                                  reachedLimit: part.outcome == .stateLimitReached))
        }
        let unswapped = plan.unswapped
        let full = unswapped.isEmpty ? nil : try rest(claims.only(unswapped), false)
        return .merging(parts, full: full, searches: searches)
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
    /// One report of a check made of searches with swaps and, for the other claims, a search without them. The
    /// outcome is the most serious of the searches' outcomes, with its trace.
    static func merging(_ swapped: [CheckReport], full: CheckReport?, searches: [SwappedSearch]) -> CheckReport {
        let parts = swapped + (full.map { [$0] } ?? [])
        let first = parts[0]
        var claims: [String: ClaimResult] = [:]
        var witnesses: [String: Trace] = [:]
        for part in parts {
            claims.merge(part.claims) { first, _ in first }
            witnesses.merge(part.witnesses) { first, _ in first }
        }
        func rank(_ outcome: Outcome) -> Int {
            switch outcome {
            case .crashed: 0
            case .violated: 1
            case .stopped: 2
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
                                 fairnessAssumed: (full ?? first).fairnessAssumed, maximumStates: first.maximumStates,
                                 distinctStates: full?.distinctStates, transitions: full?.transitions, depth: full?.depth,
                                 trace: deciding.trace, witnesses: witnesses, copies: first.copies)
        report.violatedId = deciding.violatedId
        report.swappedSearches = searches
        if let full {
            report.recovery = full.recovery
            report.reduction = full.reduction
            report.reductionUnavailable = full.reductionUnavailable
            report.linkedRoles = full.linkedRoles
            report.exploredKeys = full.exploredKeys
            report.replayedLinkedWitnesses = full.replayedLinkedWitnesses
        }
        return report
    }
}
