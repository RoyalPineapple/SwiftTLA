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
        var report: CheckReport?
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
            if case .exhausted = result.outcome, let coverage = result.runs {
                if runs == nil { runs = coverage } else { runs?.include(coverage) }
            }
            var current = try CheckReport(model: scenario.name, search: result, describedBy: first, claims: selection,
                                          swaps: (search, report))
            if case .violated = current.outcome {
                for later in plan.searches.dropFirst(position + 1) {
                    for property in later.claims { current.claims[ClaimSelection<Machine>.name(property)] = .undetermined }
                }
                return current
            }
            report = current
        }
        return report
    }
}

extension TLAValue {
    /// A swapped value as a report names it: a case's text without quotes.
    var reportText: String {
        switch self {
        case .string(let text), .constant(let text): text
        default: description
        }
    }
}
