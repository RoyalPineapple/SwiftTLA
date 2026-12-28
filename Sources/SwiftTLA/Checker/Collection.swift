extension CheckerRun {
    /// Only the authored Checker schedules sources. Stream each response back
    /// before asking for another start or expanding another source. Return the
    /// first non-collection request to the caller that owns its evidence.
    static func collect<Start>(
        _ starts: [Start], ask: (Checker.StepInput) throws -> Checker.Output,
        initial: (Start) throws -> Checker.Output?,
        expand: (_ source: Int, _ probe: Bool) throws -> Checker.Output
    ) throws -> Checker.Output {
        guard case .initialStates = try ask(.start) else { throw ComposedRefusal(action: "expected initial states") }
        var interrupted: Checker.Output?
        for start in starts {
            interrupted = try initial(start)
            if interrupted != nil { break }
        }
        var question = try interrupted ?? ask(.initialsDone)
        while true {
            switch question {
            case .expand(let state):
                try Task.checkCancellation()
                question = try expand(state.number - 1, false)
            case .probeStop(let state):
                try Task.checkCancellation()
                question = try expand(state.number - 1, true)
            default: return question
            }
        }
    }

    /// The scope already selected its concrete starts and occurrences. It
    /// needs no claims or second numbered graph from the checker.
    init(concreteLimit limit: Int) throws {
        guard limit > 0 else { throw ExplorationError.invalidStateLimit(limit) }
        self.init(configuration: .init(budget: limit, goals: 0, invariants: 0, usesView: false,
            frozenFields: 0, shorterStops: false, stopOnViolation: false, stopOnReachability: false,
            retainGraph: false, temporalClaims: 0))
    }

    /// Intern into the consumer's actual state column. Every accepted
    /// occurrence still refers to its own edge, including repeated targets.
    mutating func admit<State, Key: Hashable>(
        _ state: State, key: Key, states: inout [State], index: inout [Key: Int]
    ) throws -> Int {
        let known = index[key]
        switch try review(permitted: true, constraint: { true }, identity: { (known, false) }) {
        case .admitted(let assigned) where known == nil && assigned.number == states.count + 1:
            let id = states.count
            states.append(state)
            index[key] = id
            return id
        case .retained(let assigned):
            guard let known, known == assigned.number - 1 else { throw ExplorationError.configurationMismatch }
            return known
        case .finished(.stateLimit):
            throw ExplorationError.stateLimitExceeded(checker.budget)
        default: throw ComposedRefusal(action: "invalid concrete arrival")
        }
    }
}
