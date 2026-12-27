/// One run of the authored Checker. Keep its struct between replies so its graph and work tables stay in place.
/// Every reply settles before the next one.
struct CheckerRun {
    private var held: _ModelRun<Replies>

    init(configuration: Checker.Configuration) {
        held = _ModelRun(model: Replies(checker: Checker(
            budget: configuration.budget, goals: configuration.goals, invariants: configuration.invariants,
            usesView: configuration.usesView, frozenFields: configuration.frozenFields,
            shorterStops: configuration.shorterStops, stopOnViolation: configuration.stopOnViolation,
            stopOnReachability: configuration.stopOnReachability, retainGraph: configuration.retainGraph,
            temporalClaims: configuration.temporalClaims)))
    }

    /// Use the same deterministic run as sendTakingOnlyOutcome. The runtime schedules all owned turns and
    /// delivers the top model's outputs in order. Only the struct is needed between inputs.
    mutating func send(_ reply: Checker.Action) throws -> [Checker.Output] {
        var committed = 0
        var outputs: [Checker.Output] = []
        let accepted = try ChoicePicker.$current.withValue(nil) {
            try held.drive(input: reply, guarded: false, committed: &committed,
                           publish: { model in
                outputs += model._said
                model._said.removeAll(keepingCapacity: true)
            }, settle: { _, _ in }, retry: { _, _ in false })
        }
        guard accepted else { throw ComposedRefusal(action: "\(reply)") }
        return outputs
    }

    var exploredGraph: StateGraph { held.model.checker.graph }
    var level: Int { held.model.checker.explore.exploration.level }
    var freezeHits: [Int] { held.model.checker.explore.hits }
    var unfrozenMove: Bool { held.model.checker.explore.unfrozenMove }

    /// Event consumers have already emitted the individual claim failures at this arrival.
    /// The remaining output tells the visitor where to resume. A nonterminal evaluation failure
    /// resumes the current row directly without asking a question.
    mutating func question(after answer: Checker.Action) throws -> Checker.Output? {
        var question: Checker.Output?
        for output in try send(answer) {
            if case .found = output { continue }
            guard question == nil else { throw ComposedRefusal(action: "multiple validation questions") }
            question = output
        }
        return question
    }

    mutating func ask(_ answer: Checker.Action) throws -> Checker.Output {
        guard let request = try question(after: answer) else {
            throw ComposedRefusal(action: "missing validation question")
        }
        return request
    }

    /// A reply is an owned call of the Checker's own action. The small @In domains enumerate its sample checks.
    /// This edge accepts graph-sized answers at the size of the query. The generated dispatch still runs the
    /// author's guards, choices and output handlers. No permission is installed on the caller's task or on other models.
    private struct Replies: _LinkedModel {
        typealias _Input = Checker.Action
        typealias _Said = Checker._Said
        typealias _Turn = Checker._Turn
        var checker: Checker

        mutating func _apply(_ reply: _Input) -> Bool {
            switch reply {
            case .arrive(let changed, let containsGoal, _):
                guard changed.members.count == checker.frozenFields, containsGoal.members.count == checker.frozenFields else { return false }
            case .identity(let seen, _):
                guard seen >= 0, seen <= checker.explore.exploration.discovered else { return false }
            case .observedGoals(let found):
                guard found.members.count == checker.goals else { return false }
            case .safety(let broken):
                guard broken.members.count == checker.invariants else { return false }
            case .judged(let status, let trace):
                let graph = checker.graph
                if trace.path.isEmpty {
                    guard status != .violated, trace.loop.isEmpty, trace.edges.isEmpty else { return false }
                } else {
                    guard status == .violated, let first = trace.path.first, graph.initial.contains(first),
                          trace.edges.count + 1 == trace.path.count + trace.loop.count,
                          trace.loop.last == trace.path.last,
                          trace.path.allSatisfy({ $0 > 0 && $0 <= graph.count }),
                          trace.loop.allSatisfy({ $0 > 0 && $0 <= graph.count }),
                          trace.edges.allSatisfy({ $0 >= 0 && $0 <= graph.targets.count }) else { return false }
                }
            default:
                guard Checker.OwnMachine._admits(reply, on: checker) else { return false }
            }
            return _stepInPlace {
                try _pickInPlace { try Checker._perform(reply, on: &checker) }
                return true
            } == true
        }

        // All turns and outputs belong to the generated holder. Replies never reserve a mailbox.
        func _sameTurnState(as other: Self) -> Bool { checker._sameTurnState(as: other.checker) }
        static var _strong: Bool { Checker._strong }
        static func _holdsActions(_ turn: _Turn) -> Bool { Checker._holdsActions(turn) }
        static func _sends(_ turn: _Turn) -> LinkSlots { Checker._sends(turn) }
        static func _sends(_ input: _Input) -> LinkSlots { LinkSlots([_unboundedSaid]) }
        static func _port(_ said: _Said) -> Int { Checker._port(said) }
        var _said: [_Said] {
            get { checker._said }
            set { checker._said = newValue }
        }
        func _turns<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) {
            // PathSearch is the only process in Checker. Explore only requests a path when it
            // retains the graph. Streaming runs finish by emitting events directly.
            guard checker.retainGraph else { return }
            try checker._turns(visit)
        }
        mutating func _take(_ turn: _Turn) -> Bool { checker._take(turn) }
    }
}
