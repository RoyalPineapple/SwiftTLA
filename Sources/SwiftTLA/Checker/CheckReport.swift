extension CheckVerdict.Observation {
    package init(_ expectation: ValidationExpectation?) {
        switch expectation {
        case .satisfied: self = .satisfied
        case .violated: self = .violated
        case nil: self = .undetermined
        }
    }

    var validationExpectation: ValidationExpectation? {
        switch self {
        case .satisfied: .satisfied
        case .violated: .violated
        case .undetermined: nil
        }
    }
}

extension StateMachine {
    public var configurationForReport: String? { nil }
    public var copyBounds: [String: Int] { [:] }
    public static var hasStateConstraintForReport: Bool? { nil }
    public func describeForReport(_ snapshot: Snapshot) throws -> String { String(describing: snapshot) }

    public func checkReport(properties: Set<Property>, checkDeadlock: Bool, maximumStates: Int,
                            stateComparison: NativeStateComparison? = nil) throws -> CheckReport<Self> {
        try CheckReport(initial: [self], checking: .init(properties: properties, checkDeadlock: checkDeadlock,
                                                       stateComparison: stateComparison),
                              maximumStates: maximumStates, behavior: .specification, fairness: nil,
                              search: (identity: .fullSnapshot, viewOperator: nil,
                                       run: ReachabilityGraph.search([self], maximumStates: maximumStates)))
    }
}

extension GeneratedModelFields {
    @_documentation(visibility: internal)
    public var _nativeReportFields: String {
        _nativeReportFieldList.map { "\($0.name): \($0.value)" }.joined(separator: ", ")
    }

    /// Each field by its Swift name, with its value as Swift prints it, sorted by name.
    @_documentation(visibility: internal)
    public var _nativeReportFieldList: [(name: String, value: String)] {
        Self.fieldIdentities.sorted { $0.value.swiftName < $1.value.swiftName }.map { key, field in
            (name: field.sourceName, value: _reportValue(self[keyPath: key]))
        }
    }
}

/// A value as a report shows it: cases by their own names, a set's and a dictionary's members in one order every run,
/// strings in quotes. Swift prints the members of a collection by their full type names, in hash order. A type that
/// describes itself keeps its own description.
@_documentation(visibility: internal)
public func _reportValue(_ value: Any) -> String {
    if let text = value as? String { return String(reflecting: text) }
    let mirror = Mirror(reflecting: value)
    func fields(_ children: Mirror.Children) -> String {
        children.map { child in
            let shown = _reportValue(child.value)
            guard let label = child.label, !label.hasPrefix(".") else { return shown }
            return label + ": " + shown
        }.joined(separator: ", ")
    }
    switch mirror.displayStyle {
    case .optional:
        return mirror.children.first.map { _reportValue($0.value) } ?? "nil"
    case .collection:
        return "[" + mirror.children.map { _reportValue($0.value) }.joined(separator: ", ") + "]"
    case .set:
        return "[" + _reportSorted(mirror.children.map(\.value), by: { $0 }).map(_reportValue).joined(separator: ", ") + "]"
    case .dictionary:
        let pairs = mirror.children.compactMap { child -> (key: Any, value: Any)? in
            let pair = Array(Mirror(reflecting: child.value).children)
            return pair.count == 2 ? (pair[0].value, pair[1].value) : nil
        }
        guard !pairs.isEmpty else { return "[:]" }
        return "[" + _reportSorted(pairs, by: \.key).map { _reportValue($0.key) + ": " + _reportValue($0.value) }
            .joined(separator: ", ") + "]"
    case .tuple:
        return "(" + fields(mirror.children) + ")"
    case .enum where !(value is CustomStringConvertible):
        guard let payload = mirror.children.first, let name = payload.label else { return String(describing: value) }
        let inner = Mirror(reflecting: payload.value)
        return name + (inner.displayStyle == .tuple ? "(" + fields(inner.children) + ")" : "(" + _reportValue(payload.value) + ")")
    case .struct where !(value is CustomStringConvertible):
        return "\(type(of: value))(" + fields(mirror.children) + ")"
    default:
        return String(describing: value)
    }
}

/// The items in the order a report shows them: a `CaseIterable` id in the order its type lists its cases, a number by
/// value, and anything else by its text.
private func _reportSorted<Item>(_ items: [Item], by id: (Item) -> Any) -> [Item] {
    func positions<Cases: CaseIterable>(_: Cases.Type) -> [AnyHashable: Int] {
        Dictionary(Cases.allCases.enumerated().compactMap { position, value in
            (value as? AnyHashable).map { ($0, position) }
        }) { first, _ in first }
    }
    let listed = items.first.flatMap { type(of: id($0)) as? any CaseIterable.Type }.map { positions($0) } ?? [:]
    return items.map { item in
        let id = id(item)
        return (position: (id as? AnyHashable).flatMap { listed[$0] } ?? .max, text: _reportValue(id), item: item)
    }.sorted { lhs, rhs in
        lhs.position != rhs.position ? lhs.position < rhs.position : _reportOrder(lhs.text, rhs.text)
    }.map(\.item)
}

/// Numbers by value, so `2` comes before `10`; anything else by its text.
private func _reportOrder(_ lhs: String, _ rhs: String) -> Bool {
    func number(_ text: String) -> Int? { Int(text.prefix { $0 == "-" || $0.isNumber }) }
    if let left = number(lhs), let right = number(rhs), left != right { return left < right }
    return lhs < rhs
}

/// The ids of a claim made for each id, in one order. Two sets with the same members can list them in different
/// orders, and a report finds the failing id by its position.
@_documentation(visibility: internal)
public func _claimIds<Ids: Sequence>(_ ids: Ids) -> [Ids.Element] {
    _reportSorted(Array(ids)) { $0 }
}

/// How a native check identifies states during search.
public enum NativeSearchIdentity: String, Codable, Sendable {
    /// The complete execution snapshot supplies the visited-state identity.
    case fullSnapshot
    /// Different complete snapshots can share a VIEW identity. A verdict applies to the
    /// retained representatives and any constraint boundaries evaluated by the check.
    case view
    /// States that a swap of values the compiler proved interchangeable turns into each other share an identity. Every
    /// checked claim is unchanged by those swaps, so a verdict covers every state, as with `fullSnapshot`.
    case symmetry
}

/// How the visited-state table resolves a hash match.
public enum NativeStateComparison: String, Codable, Sendable {
    /// A hash match is followed by equality of the search identities.
    case exact
    /// A matching 64-bit fingerprint counts as the same state without an equality check.
    case fingerprint64

    fileprivate var description: String {
        switch self {
        case .exact: "exact equality"
        case .fingerprint64: "64-bit fingerprints"
        }
    }
}

/// Where the invocation obtained its candidate starts.
public enum NativeStartingSelection: Equatable, Sendable {
    case currentSnapshot
    /// Candidates returned by the scenario. This does not certify coverage of all legal starts.
    case configuredCandidates
    /// The invocation sampled an initial domain before starting the graph traversal or random walks.
    case sampledCandidates

    fileprivate var description: String {
        switch self {
        case .currentSnapshot: "current snapshot"
        case .configuredCandidates: "configured candidates"
        case .sampledCandidates: "sampled candidates"
        }
    }
}

public enum NativeFairnessResolution: Equatable, Sendable {
    /// Initial-and-next behavior does not request fairness.
    case notRequested
    /// The scope query succeeded. Temporal analysis can still be unavailable.
    case resolved
    /// The scope query threw, so no fairness conclusions can be drawn from the traversal.
    case unavailable
}

/// Constraint rejections actually observed, counting candidate occurrences.
public struct NativeConstraintExclusions: Equatable, Sendable {
    public internal(set) var initialStateCandidates = 0
    public internal(set) var successorStateCandidates = 0
    /// Candidates rejected by the action constraint before applying a successor state constraint.
    public internal(set) var actionCandidates = 0
    /// Ordinary machine moves excluded by a previously solved component.
    public internal(set) var frozenCandidates = 0
}

/// Counts from the actual traversal up to the report's stopping point.
public struct NativeTraversalCoverage: Equatable, Sendable {
    public let identity: NativeSearchIdentity
    public let stateComparison: NativeStateComparison
    public let initialIdentities: Int
    public let distinctStates: Int
    public let retainedTransitions: Int
    /// Highest one-based breadth-first level among the distinct states: 1 when only initial states were reached.
    public let maximumLevel: Int
    /// Whether a different complete snapshot was omitted by VIEW so far. Nil if VIEW evidence is unavailable or unused.
    public let viewOmittedSnapshots: Bool?
    /// Whether a fingerprint collision omitted a snapshot. Nil if fingerprint hits were not compared.
    public let fingerprintOmittedSnapshots: Bool?
    public let checkingContextAccess: NativeCheckingContextAccess
    public let exclusions: NativeConstraintExclusions
    /// Steps refused because a wire's queue was full, for a model with wires. Nil for other machines.
    public let queueCapacityRejections: Int?
}

/// Findings from one concrete native check. Witnesses retain complete execution snapshots.
public struct CheckReport<Machine: StateMachine>: Sendable, CustomStringConvertible {
    public enum Outcome: Sendable {
        case counterexample(SafetyCounterexample<Machine>)
        case exhausted(ReachabilityGraph<Machine>)
        case incomplete
    }

    /// Why the graph traversal stopped, independently of any selected requirement's verdict.
    public enum StopReason: Equatable, Sendable {
        case exhausted
        /// A safety finding stopped graph traversal. An exhausted graph may also report a failed requirement.
        case counterexample
        case stateLimit
    }

    /// A reason this report cannot substantiate exact, complete exploration from all legal starts.
    public enum ExactExplorationUnmetReason: Equatable, Sendable {
        case projectedSearch
        case fingerprintComparison
        case startsNotExhaustive(NativeStartingSelection)
        case searchStopped(StopReason)
        case traversalUnavailable
        case excludedCandidates(NativeConstraintExclusions)
        case traversalDependentBehavior
        case propertiesNotSelected(Set<Machine.Property>)
        case propertiesUndetermined(Set<Machine.Property>)
        case deadlockNotSelected
        case deadlockUndetermined
    }

    /// Evidence that the requested checks have definite observations from complete exact exploration.
    /// The observed result and the expectation for each check remain in `coverage`.
    public struct ExactCompletion: Sendable {
        public let coverage: Coverage
        public let requiredProperties: Set<Machine.Property>
        public let checksDeadlock: Bool

        fileprivate init(coverage: Coverage, requiredProperties: Set<Machine.Property>, checksDeadlock: Bool) {
            self.coverage = coverage
            self.requiredProperties = requiredProperties
            self.checksDeadlock = checksDeadlock
        }
    }

    public enum ExactExplorationEvidence: Sendable {
        case complete(ExactCompletion)
        case insufficient([ExactExplorationUnmetReason])
    }

    /// The scope and findings of this invocation, without the graph or witness payloads.
    public struct Coverage: Sendable {
        public let stopReason: StopReason
        /// Nil unless traversal stopped on a decisive safety finding.
        public let counterexampleAdmission: NativeCounterexampleAdmission?
        public let searchIdentity: NativeSearchIdentity
        /// The actual comparison. Nil when the traversal did not return this evidence.
        public let stateComparison: NativeStateComparison?
        public let selectedViewOperator: String?
        public let selectedViewName: String?
        /// Candidate starts supplied to the traversal, before constraints or VIEW deduplication.
        public let startingCandidates: Int
        public let maximumStates: Int
        public let context: Context
        public let propertyResults: [Machine.Property: SelectionResult]
        public let goals: [Machine.Property: GoalObservation]
        public let omittedProperties: Set<Machine.Property>
        public let deadlockResult: SelectionResult?
        public let publicActions: [PublicActionResult]
        public let effectiveFairness: [FairnessScope]?
        public let selectionSummary: SelectionSummary
        fileprivate let traversalMatchesOutcome: Bool
        fileprivate let exhaustedStartsMatch: Bool

        /// Requires a complete exact traversal from all legal starts and a definite observation for each requested check.
        public func exactExplorationEvidence(requiring properties: Set<Machine.Property>,
                                             checkDeadlock: Bool = false) -> ExactExplorationEvidence {
            let reasons = exactExplorationUnmetReasons(requiring: properties, checkDeadlock: checkDeadlock)
            if !reasons.isEmpty { return .insufficient(reasons) }
            return .complete(.init(coverage: self, requiredProperties: properties, checksDeadlock: checkDeadlock))
        }

        /// Checks the scope and definiteness of the evidence for the requested checks.
        /// Use the selection results to compare observed and expected outcomes separately.
        public func exactExplorationUnmetReasons(requiring properties: Set<Machine.Property>,
                                                 checkDeadlock: Bool = false) -> [ExactExplorationUnmetReason] {
            // A VIEW can exhaust its representatives while hiding a violating snapshot. Exhaustion alone cannot certify full coverage.
            // [Compiler invariants](../../SwiftTLACompiler/README.md#search-coverage)
            let traversal = context.traversal
            let missing = properties.subtracting(propertyResults.keys)
            let undetermined = properties.subtracting(missing).filter { propertyResults[$0]?.observed == nil }
            return ExactExplorationVerdict.Limit.allCases.compactMap { limit -> ExactExplorationUnmetReason? in
                let scopeLimit = ExactExplorationVerdict.scopeLimitApplies(limit, projected: searchIdentity == .view,
                    fingerprints: stateComparison == .fingerprint64, exhaustiveStarts: context.enumeratesAllInitialStates,
                    configuredStarts: context.startingSelection == .configuredCandidates, startsMatch: exhaustedStartsMatch,
                    exhausted: stopReason == .exhausted, excluded: traversal.map { $0.exclusions != NativeConstraintExclusions() } == true)
                let claimLimit = ExactExplorationVerdict.claimLimitApplies(limit,
                    traversalDependent: traversal?.checkingContextAccess.mayDependOnTraversal == true, traversalAvailable: traversalMatchesOutcome,
                    missingProperties: !missing.isEmpty, unknownProperties: !undetermined.isEmpty, needsDeadlock: checkDeadlock,
                    deadlockSelected: deadlockResult != nil, deadlockDefinite: deadlockResult?.observed != nil)
                guard scopeLimit || claimLimit else { return nil }
                return switch limit {
                case .projected: .projectedSearch
                case .fingerprints: .fingerprintComparison
                case .starts: .startsNotExhaustive(context.startingSelection)
                case .stopped: .searchStopped(stopReason)
                case .excluded: traversal.map { .excludedCandidates($0.exclusions) }
                case .traversalDependent: .traversalDependentBehavior
                case .unavailable: .traversalUnavailable
                case .propertiesNotSelected: .propertiesNotSelected(missing)
                case .propertiesUndetermined: .propertiesUndetermined(undetermined)
                case .deadlockNotSelected: .deadlockNotSelected
                case .deadlockUndetermined: .deadlockUndetermined
                }
            }
        }

        /// A single line that leads with observations and carries the search scope and stopping reason.
        public var oneLineSummary: String {
            var observations: [String] = []
            let checkedProperties = propertyResults.filter { goals[$0.key] == nil }
            let failedProperties = checkedProperties.filter { $0.value.observed == .violated }
            if !failedProperties.isEmpty {
                observations.append(failedProperties.count == 1 ? "Property violated" : "\(failedProperties.count) properties violated")
            }
            let unexpectedHolds = checkedProperties.filter { $0.value.observed == .satisfied && $0.value.expected == .violated }
            if checkedProperties.values.contains(where: { $0.temporalReason == .noFairBehavior }) {
                observations.append("No reachable fair behavior")
            }
            if !unexpectedHolds.isEmpty {
                observations.append(unexpectedHolds.count == 1 ? "Property held" : "\(unexpectedHolds.count) properties held")
            }
            if deadlockResult?.observed == .violated { observations.append("Deadlock observed") }
            if deadlockResult?.observed == .satisfied, deadlockResult?.expected == .violated { observations.append("Deadlock absent") }
            if publicActions.contains(where: { $0.verdict == .failed }) { observations.append("Public action check failed") }
            let reachedGoal = goals.values.contains { goal in
                if case .reached = goal { return true }
                return false
            }
            if reachedGoal {
                observations.append("Goal reached")
            }
            if goals.values.contains(.unreachable) { observations.append("Goal unreachable within search scope") }
            if goals.values.contains(.notReachedWithinView) { observations.append("Goal not reached within VIEW") }
            if goals.values.contains(.notReachedWithinTraversal) { observations.append("Goal not reached within this traversal") }
            if observations.isEmpty {
                switch selectionSummary {
                case .undetermined: observations.append("Selected checks undetermined")
                case .metWithinScope: observations.append("Selected checks held")
                case .noRequirements, .failed: observations.append("No property finding")
                }
            }

            var scope: [String] = []
            if searchIdentity == .view {
                let view = selectedViewName ?? selectedViewOperator
                scope.append(view.map { "VIEW \($0)" } ?? "VIEW")
                if let omitted = context.traversal?.viewOmittedSnapshots {
                    scope.append(omitted ? "VIEW omitted snapshots" : "no VIEW omissions observed")
                }
            } else {
                scope.append("full snapshot identity")
            }
            scope.append(stateComparison?.description ?? "state comparison unavailable")
            if context.traversal?.fingerprintOmittedSnapshots == true { scope.append("fingerprints omitted snapshots") }
            if context.traversal?.checkingContextAccess.mayDependOnTraversal == true { scope.append("checking traversal scope") }
            if let capacity = context.wireQueueCapacity {
                var bound = "queue capacity at most \(capacity) per wire"
                if let rejected = context.traversal?.queueCapacityRejections { bound += ", \(rejected) capacity rejections" }
                scope.append(bound)
            }
            if let excluded = context.traversal?.exclusions {
                scope.append("excluded candidates \(excluded.initialStateCandidates) initial, "
                    + "\(excluded.successorStateCandidates) state, \(excluded.actionCandidates) action")
            }
            if let count = context.traversal?.exclusions.frozenCandidates, count > 0 {
                scope.append("\(count) moves excluded by global freeze")
            }
            if !omittedProperties.isEmpty {
                scope.append(omittedProperties.count == 1 ? "1 property omitted" : "\(omittedProperties.count) properties omitted")
            }
            let omitted = CheckReport.nonPropertyOmissions(deadlock: deadlockResult, publicActions: publicActions)
            if !omitted.isEmpty { scope.append("omitted " + omitted.joined(separator: ", ")) }
            let candidates = startingCandidates == 1 ? "1 starting candidate" : "\(startingCandidates) starting candidates"
            let sources = context.enumeratesAllInitialStates ? "all legal starts" : context.startingSelection.description
            scope.append(candidates + " (\(sources))")

            let stop = switch stopReason {
            case .exhausted: "search exhausted within \(maximumStates)-state limit"
            case .counterexample: "stopped on counterexample within \(maximumStates)-state limit"
            case .stateLimit: "stopped at \(maximumStates)-state limit"
            }
            return ([observations.joined(separator: ", ")] + scope + [stop, "selected requirements \(selectionSummary.label)"])
                .joined(separator: " · ")
        }
    }

    /// Whether the selected requirements matched their expected outcomes in this report's search scope.
    public enum SelectionSummary: Equatable, Sendable {
        /// No requirement was selected. Reachability observations without an expectation are informational.
        case noRequirements
        /// Every selected requirement matched, including any expected violation.
        case metWithinScope
        /// At least one selected requirement failed.
        case failed
        /// A selected requirement has no established verdict and none is known to have failed.
        case undetermined

        fileprivate mutating func record(_ observed: ValidationExpectation?, expecting expected: ValidationExpectation) {
            let previous: CheckVerdict.Summary = switch self {
            case .noRequirements: .noRequirements
            case .metWithinScope: .metWithinScope
            case .undetermined: .undetermined
            case .failed: .failed
            }
            self = switch CheckVerdict.updateSummary(previous, observed: .init(observed), expecting: .init(expected)) {
            case .noRequirements: .noRequirements
            case .metWithinScope: .metWithinScope
            case .undetermined: .undetermined
            case .failed: .failed
            }
        }

        fileprivate var label: String {
            switch self {
            case .noRequirements: "NONE"
            case .metWithinScope: "MET WITHIN SCOPE"
            case .failed: "FAILED"
            case .undetermined: "UNDETERMINED"
            }
        }
    }

    public enum Goal: Sendable {
        /// A matched arrival. The boundary flag is true for a match outside the constrained graph,
        /// false for a match inside it, and nil when the report has not classified the match.
        case reached(path: [(action: Machine.Action?, state: Machine.Snapshot)], atConstraintBoundary: Bool?)
        /// No match after exhaustion of the selected search, with no known VIEW omissions.
        case unreachable
        /// No match among checked representatives or constraint probes. VIEW omitted complete snapshots.
        case notReachedWithinView
        case notReachedWithinTraversal
        case undetermined

        fileprivate var observation: GoalObservation {
            switch self {
            case .reached(_, let boundary): .reached(atConstraintBoundary: boundary)
            case .unreachable: .unreachable
            case .notReachedWithinView: .notReachedWithinView
            case .notReachedWithinTraversal: .notReachedWithinTraversal
            case .undetermined: .undetermined
            }
        }
    }

    /// The goal observation included in a coverage summary, without the witness path.
    public enum GoalObservation: Equatable, Sendable {
        case reached(atConstraintBoundary: Bool?)
        case unreachable
        case notReachedWithinView
        case notReachedWithinTraversal
        case undetermined
    }

    /// What the search established and what the caller required for one selection.
    public struct SelectionResult: Equatable, Sendable {
        /// Nil when the check did not establish a verdict. For a goal, .satisfied means reached
        /// and .violated means no match in the exhausted search scope. See `Coverage.goals` for the scope of a missing goal.
        public let observed: ValidationExpectation?
        /// Nil for an informational observation with no required result.
        public let expected: ValidationExpectation?
        /// The temporal check's reason, including an empty fair behavior population.
        public let temporalReason: TemporalDiagnosticReason?
        public let refinementUnavailableReason: NativeRefinementUnavailableReason?

        fileprivate init(observed: ValidationExpectation?, expected: ValidationExpectation?,
                         temporalReason: TemporalDiagnosticReason? = nil,
                         refinementUnavailableReason: NativeRefinementUnavailableReason? = nil) {
            self.observed = observed
            self.expected = expected
            self.temporalReason = temporalReason
            self.refinementUnavailableReason = refinementUnavailableReason
        }
    }

    public struct FairnessScope: Sendable {
        public let name: String
        public let isStrong: Bool
        public let usesProjection: Bool

        /// The scope as the report names it, such as `weak advance`.
        public var reportDescription: String {
            "\(isStrong ? "strong" : "weak") \(name)" + (usesProjection ? " (projected progress)" : "")
        }

        package init(_ condition: MachineFairnessCondition<Machine.Snapshot, Machine.Action>) {
            name = condition.name
            isStrong = condition.isStrong
            usesProjection = condition.changes != nil
        }
    }

    /// Settings for this graph traversal, available even when search stops early.
    public struct Context: Sendable {
        public struct Scenario: Sendable {
            public let displayName: String
            /// The scenario's configured mode. A check report always runs a graph traversal.
            public let configuredCheckingMode: ValidationCheckingMode
            /// The selection for formal export. Native graph traversal does not apply this symmetry.
            public let formalSymmetry: String?
            /// The requested profile. Actual fairness scopes are reported separately.
            public let selectedFairnessProfile: String?
            public let startingSelection: NativeStartingSelection
            public let enumeratesAllInitialStates: Bool
            /// An authored VIEW name when a named view was selected.
            public let selectedViewName: String?
        }

        public let behavior: ModelBehavior
        /// Nil for a check started from the current machine. Scenario inputs are listed in `startingSnapshots`.
        public let scenario: Scenario?
        public let hasActionConstraint: Bool
        /// The `@ActionConstraint` methods that limited which steps the search followed, in source order.
        public let actionConstraintNames: [String]
        /// The `@Constraint` properties that limited which states the search expanded, in source order.
        public let stateConstraintNames: [String]
        /// Effective maximum messages per sender queue. Nil for machines without an exposed queue bound.
        public let wireQueueCapacity: Int?
        /// Nil when the machine provides no declaration metadata.
        public let hasStateConstraint: Bool?
        public let startingSelection: NativeStartingSelection
        /// The supplied candidates include every legal start for the configuration, before constraints.
        public let enumeratesAllInitialStates: Bool
        /// Nil when the search did not expose traversal counts.
        public let traversal: NativeTraversalCoverage?
        /// The machine's configuration description, if provided by the machine.
        public let configurationDescription: String?
        /// Scopes supplied by the scenario, or an empty list for initial-and-next behavior.
        /// Nil if machine defaults apply or the scenario's query failed.
        public let suppliedFairness: [FairnessScope]?
        /// Scopes passed to the actual traversal, including before an early stop. These can be
        /// known even if evaluating the scopes later fails or temporal analysis is unavailable.
        public let traversalFairness: [FairnessScope]
        public let fairnessResolution: NativeFairnessResolution
    }

    package struct Requirements {
        package var properties: [Machine.Property: ValidationExpectation] = [:]
        package var deadlock: ValidationExpectation?
        package var publicActions: [PublicActionResult] = []
    }

    public let outcome: Outcome
    public let selectionSummary: SelectionSummary
    /// The actual candidate starts supplied to the traversal, before state constraints or VIEW deduplication.
    public let startingSnapshots: [Machine.Snapshot]
    public let context: Context
    public let maximumStates: Int
    public let checking: ModelChecks<Machine.Property>
    public let searchIdentity: NativeSearchIdentity
    /// The actual comparison. Nil when the traversal did not return this evidence.
    public let stateComparison: NativeStateComparison?
    /// The selected formal VIEW operator, when the scenario provides its name.
    public let selectedViewOperator: String?
    /// The source name of the selected VIEW, when separately declared.
    public let selectedViewName: String?
    public let propertyResults: [Machine.Property: SelectionResult]
    /// Nil if deadlock checking was not selected.
    public let deadlockResult: SelectionResult?
    public let goals: [Machine.Property: Goal]
    /// The graph's fairness scopes. Nil for an early stop or when the fairness query failed.
    public let effectiveFairness: [FairnessScope]?
    public let publicActions: [PublicActionResult]
    public let description: String
    private let describeStartingSnapshot: @Sendable (Machine.Snapshot) throws -> String
    private let exhaustedStartsMatch: Bool

    /// A typed summary for clients that present results without reading the diagnostic text.
    public var coverage: Coverage {
        let stopReason: StopReason = switch outcome {
        case .exhausted: .exhausted
        case .counterexample: .counterexample
        case .incomplete: .stateLimit
        }
        let counterexampleAdmission: NativeCounterexampleAdmission? = if case .counterexample(let witness) = outcome {
            witness.admission
        } else {
            nil
        }
        let traversalMatchesOutcome: Bool = if let traversal = context.traversal,
            traversal.identity == searchIdentity, traversal.stateComparison == stateComparison {
            switch outcome {
            case .exhausted(let graph):
                graph.searchIdentity == traversal.identity && graph.stateComparison == traversal.stateComparison
            case .counterexample, .incomplete: true
            }
        } else {
            false
        }
        return .init(stopReason: stopReason, counterexampleAdmission: counterexampleAdmission, searchIdentity: searchIdentity,
            stateComparison: stateComparison, selectedViewOperator: selectedViewOperator, selectedViewName: selectedViewName,
            startingCandidates: startingSnapshots.count, maximumStates: maximumStates, context: context,
            propertyResults: propertyResults, goals: goals.mapValues(\.observation),
            omittedProperties: Self.omittedProperties(checking),
            deadlockResult: deadlockResult,
            publicActions: publicActions, effectiveFairness: effectiveFairness, selectionSummary: selectionSummary,
            traversalMatchesOutcome: traversalMatchesOutcome, exhaustedStartsMatch: exhaustedStartsMatch)
    }

    /// Describe candidate starts in traversal input order. Pass a limit to request only a prefix.
    /// The report's default description shows at most three candidates.
    public func startingSnapshotDescriptions(upTo limit: Int? = nil) throws -> [String] {
        try startingSnapshots.prefix(max(0, limit ?? startingSnapshots.count)).map(describeStartingSnapshot)
    }

    private static func omittedProperties(_ checking: ModelChecks<Machine.Property>) -> Set<Machine.Property> {
        Set(Machine.Property.allCases).subtracting(checking.properties)
    }

    private static func nonPropertyOmissions(deadlock: SelectionResult?, publicActions: [PublicActionResult]) -> [String] {
        var omissions: [String] = []
        if deadlock == nil { omissions.append("deadlock") }
        if publicActions.isEmpty { omissions.append("public action expectations") }
        return omissions
    }

    package init(initial: [Machine], checking: ModelChecks<Machine.Property>, maximumStates: Int,
         behavior: ModelBehavior, fairness: ((Machine) throws -> [MachineFairnessCondition<Machine.Snapshot, Machine.Action>])?,
         scenario: Context.Scenario? = nil,
         requirements: Requirements = .init(),
         search: (identity: NativeSearchIdentity, viewOperator: String?, run: ReachabilityGraph<Machine>.Search)) throws {
        publicActions = requirements.publicActions
        guard let machine = initial.first else { throw ExplorationError.noInitialStates }
        self.checking = checking
        self.maximumStates = maximumStates
        startingSnapshots = initial.map(\.snapshot)
        describeStartingSnapshot = { try machine.describeForReport($0) }
        var traversalSummary: MachineValidationSummary<Machine.Property>?
        var traversal: NativeTraversalCoverage?
        var traversalFairness: [FairnessScope] = []
        var fairnessResolution = NativeFairnessResolution.notRequested
        var partialFindings: ReachabilityGraph<Machine>.PartialFindings = (goals: [:], temporalSafety: [:])
        let observation = ReachabilityGraph<Machine>.CheckObservation(resolveFairness: fairness,
            fairnessResolved: { fairnessResolution = $0 ? .resolved : .unavailable },
            partialFindings: { partialFindings = $0 })
        do {
            switch try ReachabilityGraph.check(initialMachines: initial, maximumStates: maximumStates,
                checking: checking, behavior: behavior, fairness: nil, search: { checks, stopOnViolation, stopOnReachability, scopes, emit in
                    traversalFairness = scopes.map(FairnessScope.init)
                    let result = try search.run(checks.retainingInvocationScope, stopOnViolation, stopOnReachability, scopes, emit)
                    traversalSummary = result
                    traversal = result.traversal
                    return result
                }, observation: observation) {
            case .counterexample(let witness): outcome = .counterexample(witness)
            case .exhausted(let graph): outcome = .exhausted(graph)
            }
        } catch let limit as ObservedNativeStateLimit where limit.maximumStates == maximumStates {
            outcome = .incomplete
            traversal = limit.traversal
        }
        searchIdentity = traversal?.identity ?? traversalSummary?.searchIdentity ?? search.identity
        stateComparison = traversal?.stateComparison ?? traversalSummary?.stateComparison
        selectedViewOperator = searchIdentity == .view ? search.viewOperator : nil
        selectedViewName = searchIdentity == .view ? scenario?.selectedViewName : nil

        func name(_ property: Machine.Property) -> String {
            Machine.propertyDisplayNames[property] ?? String(describing: property)
        }
        // A public state description can hide control state. Number the complete snapshots
        // encountered in this report's paths, reusing the number on a return to the same state.
        var snapshotIDs: [Machine.Snapshot: Int] = [:]
        func describeTraceState(_ state: Machine.Snapshot) throws -> String {
            let id = snapshotIDs[state] ?? snapshotIDs.count
            snapshotIDs[state] = id
            return try "\(machine.describeForReport(state)) [snapshot \(id)]"
        }
        func step(_ action: Machine.Action?, _ state: Machine.Snapshot) throws -> String {
            let label = action.map { ".\($0)" } ?? "unchanged (implicit stutter)"
            let requests = action == nil ? [] : try machine.describeEffects(arrivingAt: state)
            let effects = requests.isEmpty ? "" : " · requested " + requests.joined(separator: ", ")
            return try "\(label) → \(describeTraceState(state))\(effects)"
        }
        func describeFairness(_ scopes: [FairnessScope]) -> String {
            if scopes.isEmpty { return "none" }
            return scopes.map(\.reportDescription).joined(separator: ", ")
        }
        var lines = ["Search identity · \(searchIdentity == .view ? "VIEW" : searchIdentity == .symmetry ? "swapped values" : "full snapshot")",
                     "State comparison · \(stateComparison?.description ?? "unavailable")"]
        if let freeze = checking.globalFreeze {
            let names = freeze.fields.map(\.swiftName).joined(separator: ", ")
            lines.append("Global freeze · \(names) stop changing after the first layer containing \(freeze.goal) in each field")
        }
        if searchIdentity == .view {
            lines.append("Different complete snapshots may share this identity. Checks are scoped to retained representatives.")
            lines.append("Invariants and reachability also check applicable constraint boundaries.")
            if let selectedViewOperator { lines.append("VIEW operator · \(selectedViewOperator)") }
            if let selectedViewName { lines.append("VIEW name · \(selectedViewName)") }
        }
        let contextAccess = traversal?.checkingContextAccess ?? traversalSummary?.checkingContextAccess
        let reportsTraversalContext = contextAccess?.mayDependOnTraversal == true
        let traceStart = contextAccess?.accessed == true ? "Observed traversal path from" : "From"
        if contextAccess?.readsRegisters == true {
            lines.append("Checked transitions read shared checking registers")
        } else if contextAccess?.registerMutationMayRead == true {
            lines.append("Checked transitions mutated registers and may have read their prior values")
        } else if contextAccess?.writesRegisters == true {
            lines.append("Checked transitions wrote checking registers")
        }
        if contextAccess?.readsLevel == true { lines.append("Checked transitions read the checking level") }
        var goals: [Machine.Property: Goal] = [:]
        let selected = checking.properties.sorted { name($0) < name($1) }
        let selectedGoals = Set(Machine.reachabilityProperties).intersection(checking.properties)
        var summary = SelectionSummary.noRequirements
        var propertyResults: [Machine.Property: SelectionResult] = [:]
        let deadlockIntent = requirements.deadlock == .violated ? " · expected deadlock" : " · expected no deadlock"
        let deadlockVerdict: ValidationExpectation?
        func appendResult(_ property: Machine.Property, observed: ValidationExpectation?, verdict: String,
                          temporalReason: TemporalDiagnosticReason? = nil,
                          refinementUnavailableReason: NativeRefinementUnavailableReason? = nil) {
            let explicitExpectation = requirements.properties[property]
            let isGoal = selectedGoals.contains(property)
            let expected = CheckVerdict.expectedObservation(goal: isGoal, explicit: .init(explicitExpectation)).validationExpectation
            propertyResults[property] = .init(observed: observed, expected: expected, temporalReason: temporalReason,
                refinementUnavailableReason: refinementUnavailableReason)
            if let expected { summary.record(observed, expecting: expected) }
            let intent = switch (isGoal, explicitExpectation) {
            case (true, .some(.satisfied)): " · expected reachable"
            case (true, .some(.violated)): " · expected unreachable"
            case (true, nil): " · informational"
            case (false, .some(.violated)): " · expected violation"
            default: " · expected to hold"
            }
            lines.append("\(name(property))  \(verdict)\(intent)")
        }
        func appendReachedGoal(
            _ property: Machine.Property, path: [(action: Machine.Action?, state: Machine.Snapshot)], boundary: Bool?
        ) throws {
            goals[property] = .reached(path: path, atConstraintBoundary: boundary)
            let classification = boundary.map { $0 ? " · matched at constraint boundary" : "" }
                ?? " · constraint boundary unclassified"
            appendResult(property, observed: .satisfied,
                verdict: "REACHED" + (path.count == 1 ? " at start" : "") + classification)
            if let first = path.first { lines.append(try "\(traceStart) \(describeTraceState(first.state))") }
            for edge in path.dropFirst() { lines.append(try step(edge.action, edge.state)) }
        }
        func appendPriorFinding(_ property: Machine.Property) throws -> Bool {
            if let path = partialFindings.goals[property] {
                try appendReachedGoal(property, path: path, boundary: nil)
            } else if let path = partialFindings.temporalSafety[property], let first = path.first {
                appendResult(property, observed: .violated, verdict: "VIOLATED · outside the retained graph",
                    temporalReason: .violatingSafetyPrefix)
                lines.append(try "\(traceStart) \(describeTraceState(first.state))")
                for edge in path.dropFirst() { lines.append(try step(edge.action, edge.state)) }
            } else {
                return false
            }
            return true
        }
        for property in selectedGoals { goals[property] = .undetermined }
        switch outcome {
        case .counterexample(let witness):
            lines.append("COUNTEREXAMPLE")
            lines.append("Counterexample arrival · " + witness.admission.reportDescription)
            effectiveFairness = nil
            for property in selected {
                if try appendPriorFinding(property) { continue }
                let violated = witness.violations.contains(.invariant(property))
                appendResult(property, observed: violated ? .violated : nil,
                    verdict: violated ? "VIOLATED" : "UNDETERMINED · safety check stopped")
                if let location = witness.invariantLocation(for: property) {
                    lines.append("  Authored invariant (at build): \(location)")
                }
            }
            let foundDeadlock = witness.violations.contains(.deadlock)
            deadlockVerdict = foundDeadlock ? .violated : nil
            if foundDeadlock { lines.append("DEADLOCK" + deadlockIntent) }
            let transitions = witness.transitions
            if let initial = transitions.initialSnapshot { lines.append(try "\(traceStart) \(describeTraceState(initial))") }
            for edge in transitions {
                lines.append(try step(edge.action, edge.after))
                if let location = edge.sourceLocation { lines.append("  Authored branch (at build): \(location)") }
            }
        case .incomplete:
            effectiveFairness = nil
            deadlockVerdict = nil
            lines.append("INCOMPLETE · another distinct state exceeded the \(maximumStates)-state limit")
            for property in selected {
                if try appendPriorFinding(property) { continue }
                appendResult(property, observed: nil, verdict: "UNDETERMINED · state limit")
            }
        case .exhausted(let graph):
            lines.append("Search exhausted")
            deadlockVerdict = CheckVerdict.safety(violation: !graph.deadlockedStates.isEmpty,
                fingerprintsOmitted: graph.fingerprintOmittedSnapshots).validationExpectation
            if checking.checkDeadlock, deadlockVerdict == .violated { lines.append("DEADLOCK" + deadlockIntent) }
            effectiveFairness = graph.fairnessFailure == nil ? graph.selectedFairness.map(FairnessScope.init) : nil
            if !graph.temporalResults.isEmpty {
                let source = behavior == .initialAndNext ? "initial and next" : fairness == nil ? "machine default"
                    : (scenario?.selectedFairnessProfile ?? "scenario selection")
                if let effectiveFairness {
                    lines.append("Fairness (\(source)): " + describeFairness(effectiveFairness))
                } else { lines.append("Fairness unavailable") }
            }
            for property in selected {
                if selectedGoals.contains(property) {
                    switch graph.reachabilityResults[property] {
                    case .reached(let state):
                        try appendReachedGoal(property, path: graph.trace(to: state), boundary: !graph.contains(state))
                    case .unreachable:
                        goals[property] = .unreachable
                        appendResult(property, observed: .violated, verdict: "UNREACHABLE")
                    case .notReachedWithinView:
                        goals[property] = .notReachedWithinView
                        appendResult(property, observed: .violated, verdict: "NOT REACHED WITHIN VIEW")
                    case .notReachedWithinTraversal:
                        goals[property] = .notReachedWithinTraversal
                        appendResult(property, observed: CheckVerdict.goalObservation(reached: false, hasResult: true,
                            fingerprintsOmitted: graph.fingerprintOmittedSnapshots).validationExpectation,
                            verdict: "NOT REACHED WITHIN THIS TRAVERSAL")
                    case nil: appendResult(property, observed: nil, verdict: "UNDETERMINED · missing result")
                    }
                } else if let result = graph.temporalResults[property] {
                    let observed: ValidationExpectation? = switch result.status {
                    case .satisfied: .satisfied
                    case .violated: .violated
                    case .unavailable, .vacuous: nil
                    }
                    appendResult(property, observed: observed,
                        verdict: "\(String(describing: result.status).uppercased()) · \(result.reason.rawValue)",
                        temporalReason: result.reason)
                    if let prefix = result.safetyPrefix {
                        if prefix.isOutsideRetainedGraph { lines.append("The failing arrival is outside the retained graph") }
                        if let first = prefix.states.first {
                            let label = contextAccess?.accessed == true ? "Observed traversal prefix from" : "Prefix from"
                            lines.append(try "\(label) \(describeTraceState(first))")
                        }
                        for (action, state) in zip(prefix.actions, prefix.states.dropFirst()) { lines.append(try step(action, state)) }
                    }
                    if let witness = result.witness {
                        if let first = witness.prefix.first { lines.append(try "Prefix from \(describeTraceState(first))") }
                        for (action, state) in zip(witness.prefixActions, witness.prefix.dropFirst()) { lines.append(try step(action, state)) }
                        if let first = witness.cycle.first { lines.append(try "Checked fair cycle from \(describeTraceState(first))") }
                        for (action, state) in zip(witness.cycleActions, witness.cycle.dropFirst()) { lines.append(try step(action, state)) }
                        if result.status == .violated {
                            let fairness = graph.selectedFairness
                            lines += UntakenCycleActions(possible: witness.cycle.map { Array(graph.actions(leaving: $0)) },
                                taken: witness.cycleActions, isFair: { action in fairness.contains { $0.matches(action) } },
                                name: { UntakenCycleActions.name(of: $0) }).lines
                        }
                    }
                } else if Machine.invariantProperties.contains(property) {
                    let scope = reportsTraversalContext ? " within this traversal" : searchIdentity == .view ? " within VIEW scope" : ""
                    let violation = graph.safetyViolations.values.contains { $0.contains(.invariant(property)) }
                    let observed = CheckVerdict.safety(violation: violation,
                        fingerprintsOmitted: graph.fingerprintOmittedSnapshots).validationExpectation
                    let verdict = switch observed {
                    case .violated: "VIOLATED"
                    case .satisfied: "HELD in every checked state" + scope
                    case nil: "UNDETERMINED · fingerprints omitted snapshots"
                    }
                    appendResult(property, observed: observed, verdict: verdict)
                } else if Machine.refinementProperties.contains(property) {
                    switch graph.refinementVerdict(for: property) {
                    case .satisfied: appendResult(property, observed: .satisfied, verdict: "HELD")
                    case .violated: appendResult(property, observed: .violated, verdict: "VIOLATED")
                    case .unavailable(let reason):
                        let detail = switch reason {
                        case .viewOmittedSnapshots: "VIEW omitted snapshots"
                        case .fingerprintOmittedSnapshots: "fingerprints omitted snapshots"
                        case .traversalContext: "checking traversal used shared registers or level"
                        case .fairnessUnavailable: "fairness unavailable"
                        case .noFairBehavior: "no reachable fair behavior"
                        }
                        appendResult(property, observed: nil, verdict: "UNDETERMINED · " + detail,
                            refinementUnavailableReason: reason)
                    }
                } else {
                    appendResult(property, observed: nil, verdict: "UNDETERMINED · missing result")
                }
            }
        }
        if checking.checkDeadlock {
            let expected = requirements.deadlock ?? .satisfied
            deadlockResult = .init(observed: deadlockVerdict, expected: expected)
            summary.record(deadlockVerdict, expecting: expected)
            if deadlockVerdict == .satisfied { lines.append("Deadlock  ABSENT" + deadlockIntent) }
            if deadlockVerdict == nil { lines.append("Deadlock  UNDETERMINED" + deadlockIntent) }
        } else {
            deadlockResult = nil
        }
        if let scenario { lines.insert("Scenario \(scenario.displayName)", at: 0) }
        let startingSelection = scenario?.startingSelection ?? .currentSnapshot
        let allLegalStarts = scenario?.enumeratesAllInitialStates == true
        // A scenario can supply its own search. Bind its recorded roots to the starts supplied to this invocation.
        exhaustedStartsMatch = if case .exhausted(let graph) = outcome, allLegalStarts,
            graph.searchIdentity == .fullSnapshot, graph.stateComparison == .exact,
            traversal?.exclusions == NativeConstraintExclusions() {
            graph.initialStates == Set(startingSnapshots)
        } else {
            true
        }
        let source = allLegalStarts ? "all legal starts" : startingSelection.description
        let preview = try startingSnapshots.prefix(3).map(machine.describeForReport)
        lines.append("Starting candidates · \(startingSnapshots.count) · \(source)")
        let omittedStarts = startingSnapshots.count - preview.count
        let remaining = omittedStarts > 0 ? " | … \(omittedStarts) more" : ""
        lines.append("Start: " + preview.joined(separator: " | ") + remaining)
        let suppliedFairness: [FairnessScope]? = if behavior == .initialAndNext {
            []
        } else {
            fairness != nil && fairnessResolution == .resolved ? traversalFairness : nil
        }
        context = Context(behavior: behavior, scenario: scenario, hasActionConstraint: Machine.hasActionConstraint,
            actionConstraintNames: Machine.actionConstraintNames, stateConstraintNames: Machine.stateConstraintNames,
            wireQueueCapacity: Machine.wireQueueCapacity, hasStateConstraint: Machine.hasStateConstraintForReport,
            startingSelection: startingSelection, enumeratesAllInitialStates: allLegalStarts, traversal: traversal,
            configurationDescription: machine.configurationForReport,
            suppliedFairness: suppliedFairness, traversalFairness: traversalFairness, fairnessResolution: fairnessResolution)
        if let configuration = context.configurationDescription { lines.append("Configuration: " + configuration) }
        if let capacity = context.wireQueueCapacity { lines.append("Queue capacity · at most \(capacity) per wire") }
        lines.append("Scope: \(maximumStates)-state limit · deadlock checking \(checking.checkDeadlock ? "on" : "off")")
        lines.append("Traversal · native graph · \(behavior == .specification ? "specification" : "initial and next")")
        func named(_ names: [String]) -> String { names.isEmpty ? "enabled" : names.joined(separator: ", ") }
        let actionConstraint = context.hasActionConstraint ? named(context.actionConstraintNames) : "absent"
        let stateConstraintNames = context.stateConstraintNames
        let stateConstraint = context.hasStateConstraint.map { $0 ? named(stateConstraintNames) : "absent" }
            ?? "declaration unavailable"
        lines.append("Constraints · action constraint \(actionConstraint) · state constraint \(stateConstraint)")
        if let traversal {
            lines.append("Traversal counts · \(traversal.initialIdentities) initial identities · "
                + "\(traversal.distinctStates) distinct states · \(traversal.retainedTransitions) retained transitions")
            if let omitted = traversal.viewOmittedSnapshots {
                lines.append(omitted ? "VIEW omitted complete snapshots" : "No VIEW omissions observed")
            }
            if let omitted = traversal.fingerprintOmittedSnapshots {
                lines.append(omitted ? "Fingerprints omitted complete snapshots" : "No fingerprint omissions observed")
            }
            if let rejected = traversal.queueCapacityRejections { lines.append("Queue capacity rejections · \(rejected)") }
            let excluded = traversal.exclusions
            lines.append("Excluded candidates · \(excluded.initialStateCandidates) initial, \(excluded.successorStateCandidates) state, "
                + "\(excluded.actionCandidates) action")
            if excluded.frozenCandidates > 0 {
                lines.append("Excluded by global freeze · \(excluded.frozenCandidates) moves")
            }
        } else {
            lines.append("Traversal and excluded candidate counts unavailable")
        }
        if let scenario {
            lines.append("Configured mode · \(scenario.configuredCheckingMode.rawValue)")
            if let symmetry = scenario.formalSymmetry { lines.append("Formal symmetry · \(symmetry) · applies to formal export only") }
            if let profile = scenario.selectedFairnessProfile { lines.append("Selected fairness profile · \(profile)") }
        }
        switch fairnessResolution {
        case .notRequested: lines.append("Traversal fairness · not requested")
        case .unavailable: lines.append("Fairness scope resolution unavailable")
        case .resolved: lines.append("Traversal fairness · " + describeFairness(traversalFairness))
        }
        let omittedChecks = Self.omittedProperties(checking).map(name).sorted() + Self.nonPropertyOmissions(
            deadlock: deadlockResult, publicActions: publicActions)
        if !omittedChecks.isEmpty { lines.append("Checks omitted · " + omittedChecks.joined(separator: ", ")) }
        for action in publicActions {
            summary.record(action.verdict == .passed ? .satisfied : .violated, expecting: .satisfied)
            lines.append("\(action.name)  \(action.verdict) · \(action.detail)")
        }
        selectionSummary = summary
        lines.append("Selected requirements · \(summary.label)")
        self.propertyResults = propertyResults
        self.goals = goals
        description = lines.joined(separator: "\n")
    }
}
