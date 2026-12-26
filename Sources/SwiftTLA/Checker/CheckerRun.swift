/// One run of the authored Checker. Keep its struct between replies so its graph and work tables stay in place.
/// The initial machine supplies the wiring for quietness comparisons. Every reply settles before the next one.
struct CheckerRun {
    private let start: Checker.Machine
    private var held: _ModelRun<Replies, Checker.Machine>

    init(configuration: Checker.Configuration) throws {
        let start = try Checker.Machine.makeMachine(configuration: configuration)
        self.start = start
        held = _ModelRun(model: Replies(checker: try start._systemModel()))
    }

    /// Use the same deterministic run as sendTakingOnlyOutcome. The runtime schedules all owned turns and
    /// delivers the top model's outputs in order. Only the struct is needed between inputs.
    mutating func send(_ reply: Checker.Action) throws -> [Checker.Machine.Output] {
        let shape = start
        var committed = 0
        var outputs: [Checker.Machine.Output] = []
        let accepted = try ChoicePicker.$current.withValue(nil) {
            try held.drive(input: reply, guarded: false, committed: &committed,
                           store: { try shape._systemStored($0.checker) }, publish: { model in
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
    mutating func question(after answer: Checker.Action) throws -> Checker.Machine.Output? {
        var question: Checker.Machine.Output?
        for output in try send(answer) {
            if case .found = output { continue }
            guard question == nil else { throw ComposedRefusal(action: "multiple validation questions") }
            question = output
        }
        return question
    }

    mutating func ask(_ answer: Checker.Action) throws -> Checker.Machine.Output {
        guard let request = try question(after: answer) else {
            throw ComposedRefusal(action: "missing validation question")
        }
        return request
    }

    /// A reply is an owned call of the Checker's own action. The small @In domains enumerate its sample checks.
    /// This edge accepts the six graph-sized answers at the size of the query. The generated dispatch still runs the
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
            case .promised(let fairness):
                let graph = checker.graph
                guard fairness.takes.count == graph.targets.count * fairness.strong.count,
                      fairness.enabled.count == graph.count * fairness.strong.count else { return false }
            case .answered(let claim):
                guard TemporalCheck.fits(claim, graph: checker.graph) else { return false }
            default:
                guard Checker.OwnMachine._admits(reply, on: checker) else { return false }
            }
            return _stepInPlace {
                try _pickInPlace { try Checker._SwiftTLASystem.perform(reply, on: &checker) }
                return true
            } == true
        }

        // All turns and outputs belong to the generated holder. Replies never reserve a mailbox.
        static var _strong: Bool { Checker._strong }
        static func _holdsActions(_ turn: _Turn) -> Bool { Checker._holdsActions(turn) }
        static func _sends(_ turn: _Turn) -> LinkSlots { Checker._sends(turn) }
        static func _sends(_ input: _Input) -> LinkSlots { LinkSlots([_unboundedSaid]) }
        static func _port(_ said: _Said) -> Int { Checker._port(said) }
        var _said: [_Said] {
            get { checker._said }
            set { checker._said = newValue }
        }
        func _turns<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) { try checker._turns(visit) }
        mutating func _take(_ turn: _Turn) -> Bool { checker._take(turn) }
    }
}
