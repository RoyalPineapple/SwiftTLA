/// How a check decides that it has reached a state before.
public enum DirectStateComparison: Equatable, Sendable {
    /// Keeps every state and compares whole states. The result is exhaustive.
    case exact
    /// Keeps a 64-bit hash of every state. Two different states with one hash count as one, so the result is
    /// probabilistic.
    case fingerprint64
}

/// What a check found.
public struct DirectCheckReport<Model: DirectModel>: Sendable {
    /// One step of a trace: the action that ran and the state it produced. The first step has the label `start`.
    public struct Step: Equatable, Sendable {
        public let action: String
        public let state: Model

        public init(action: String, state: Model) {
            self.action = action
            self.state = state
        }
    }

    public enum Outcome: Equatable, Sendable {
        /// Every reached state satisfies every invariant and no action failed.
        case holds
        /// The last state of `trace` breaks the invariant.
        case invariantViolated(name: String, trace: [Step])
        /// An action threw an error other than `Refused`. `trace` ends in the state the action ran from.
        case actionFailed(action: String, error: String, trace: [Step])
    }

    public let comparison: DirectStateComparison
    public let outcome: Outcome
    /// Distinct states reached.
    public let states: Int
    /// Runs of an action that returned, one for each combination of choices.
    public let transitions: Int
    /// Distinct pairs of parameter values and successor, counted for each state and action.
    public let distinctEdges: Int
    /// The length of the longest shortest path from the initial state.
    public let depth: Int

    @usableFromInline
    init(comparison: DirectStateComparison, outcome: Outcome, states: Int, transitions: Int, distinctEdges: Int, depth: Int) {
        self.comparison = comparison
        self.outcome = outcome
        self.states = states
        self.transitions = transitions
        self.distinctEdges = distinctEdges
        self.depth = depth
    }
}

/// Checks every state that `initial` can reach by the model's own actions.
///
/// The search is breadth first, so a reported trace is a shortest one. It stops at the first finding. With
/// `recordsTrace` off, a finding carries only its last step and the search keeps less memory.
@inlinable
public func check<Model: DirectModel>(
    _ initial: Model,
    comparison: DirectStateComparison = .exact,
    recordsTrace: Bool = true
) -> DirectCheckReport<Model> {
    check([initial], comparison: comparison, recordsTrace: recordsTrace)
}

/// Checks every state that any of the initial states can reach.
@inlinable
public func check<Model: DirectModel>(
    _ initial: [Model],
    comparison: DirectStateComparison = .exact,
    recordsTrace: Bool = true
) -> DirectCheckReport<Model> {
    let script = ChoiceScript()
    return ChoiceScript.$current.withValue(script) {
        var search = DirectSearch(initial, comparison: comparison, recordsTrace: recordsTrace, script: script)
        search.run()
        return DirectCheckReport(
            comparison: comparison, outcome: search.outcome, states: search.states, transitions: search.transitions,
            distinctEdges: search.distinctEdges, depth: search.depth
        )
    }
}

@usableFromInline
struct DirectSearch<Model: DirectModel> {
    @usableFromInline typealias Step = DirectCheckReport<Model>.Step

    @usableFromInline let initial: [Model]
    @usableFromInline let comparison: DirectStateComparison
    @usableFromInline let recordsTrace: Bool
    @usableFromInline let script: ChoiceScript
    @usableFromInline var seenStates: Set<Model> = []
    @usableFromInline var seenFingerprints: Set<Int> = []
    @usableFromInline var arrivals: [Model: (from: Model, action: String)] = [:]
    @usableFromInline var outcome = DirectCheckReport<Model>.Outcome.holds
    @usableFromInline var states = 0
    @usableFromInline var transitions = 0
    @usableFromInline var distinctEdges = 0
    @usableFromInline var depth = 0

    @inlinable
    init(_ initial: [Model], comparison: DirectStateComparison, recordsTrace: Bool, script: ChoiceScript) {
        self.initial = initial
        self.recordsTrace = recordsTrace
        self.script = script
        self.comparison = comparison
    }

    @inlinable
    mutating func run() {
        var frontier: [Model] = []
        for state in initial where isNew(state) {
            states += 1
            if let broken = brokenInvariant(of: state) {
                outcome = .invariantViolated(name: broken, trace: trace(to: state))
                return
            }
            frontier.append(state)
        }
        while !frontier.isEmpty {
            var next: [Model] = []
            for state in frontier {
                for action in Model.actions.indices where !expand(state, action: action, into: &next) { return }
            }
            frontier = next
            if !frontier.isEmpty { depth += 1 }
        }
    }

    /// Runs one action from one state under every combination of choices. Returns false at a finding.
    @inlinable
    mutating func expand(_ state: Model, action: Int, into next: inout [Model]) -> Bool {
        let parameterCount = Model.actions[action].parameterCount
        var edges: [(parameters: [Int], target: Model)] = []
        var choices: [Int]? = []
        while let current = choices {
            do {
                let (target, label) = try successor(of: state, choosing: current, with: script) { try $0.step(action) }
                transitions += 1
                let parameters = Array(script.taken.prefix(parameterCount))
                if !edges.contains(where: { $0.parameters == parameters && $0.target == target }) {
                    edges.append((parameters, target))
                    distinctEdges += 1
                }
                if isNew(target) {
                    states += 1
                    if recordsTrace { arrivals[target] = (state, label) }
                    if let broken = brokenInvariant(of: target) {
                        let steps = recordsTrace ? trace(to: target) : [Step(action: label, state: target)]
                        outcome = .invariantViolated(name: broken, trace: steps)
                        return false
                    }
                    next.append(target)
                }
            } catch is Refused {
                // The action is not enabled under these choices.
            } catch {
                let steps = recordsTrace ? trace(to: state) : [Step(action: "start", state: state)]
                outcome = .actionFailed(action: Model.actions[action].name, error: String(describing: error), trace: steps)
                return false
            }
            choices = script.next
        }
        return true
    }

    @inlinable
    mutating func isNew(_ state: Model) -> Bool {
        switch comparison {
        case .exact: seenStates.insert(state).inserted
        case .fingerprint64: seenFingerprints.insert(state.hashValue).inserted
        }
    }

    @inlinable
    func brokenInvariant(of state: Model) -> String? {
        Model.invariants.first { !$0.holds(state) }?.name
    }

    @inlinable
    func trace(to state: Model) -> [Step] {
        var steps: [Step] = []
        var current = state
        while let arrival = arrivals[current] {
            steps.append(Step(action: arrival.action, state: current))
            current = arrival.from
        }
        steps.append(Step(action: "start", state: current))
        return steps.reversed()
    }
}
