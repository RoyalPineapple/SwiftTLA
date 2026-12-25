/// The composed `Checker` (Sources/EngineModels/Checker.swift) checking a composed model from the author's structs
/// alone: every question the Checker asks is answered by the composer (`LinkedComposition`), which runs each step in
/// place on the author's own value (`_take`, `_apply`). No second state type and no system machine. `#check` runs this
/// for a model whose process steps call or read an `@Owned` member; the shape tests run it for the composition shapes.
///
/// The run decides nothing: it hands the Checker's questions to the composer and the Checker's answer back. It judges
/// what the composer can answer today: invariants, `@Reachable` claims over a finished search, constraints, action
/// constraints, assumptions and stops. A temporal claim is left undecided (`temporalNotJudged`).
package struct LinkedCheck {
    typealias Verdict = Checker.Machine.Output

    /// How a check ended, in the words of its report.
    package enum Ending: Equatable, Sendable {
        /// The search finished, and nothing it judges failed.
        case holds
        /// An invariant broke (`broken` names it).
        case broken
        /// A process has not finished and no step can run.
        case stopped
        /// The search reached its state limit.
        case stateLimit
        /// An `@Assumption` fails at the start.
        case assumptionFails
        /// The Checker contradicted itself.
        case checkerBug
    }

    let composition: LinkedComposition
    /// The admitted states, numbered from 1 in the order the Checker admitted them.
    private(set) var states: [LinkedState] = []
    private var numbers: [LinkedState: Int] = [:]

    /// How the Checker ended: `.holds`, `.broken`, `.deadlock`, `.undecided` (the state limit), or `.noInitialStates`
    /// when an `@Assumption` fails at the start.
    private(set) var verdict: Verdict?

    /// How the check ended.
    package var ending: Ending {
        switch verdict {
        case .holds: .holds
        case .broken: .broken
        case .deadlock: .stopped
        case .undecided: .stateLimit
        case .noInitialStates: .assumptionFails
        default: .checkerBug
        }
    }
    package private(set) var starts: Set<Int> = []
    package private(set) var edges: [(from: Int, to: Int)] = []
    /// The states of the finding's trace, numbered as `states` numbers them; for a broken claim, the arrival that
    /// broke it is the last.
    package private(set) var trace: [Int] = []
    /// The claims broken at the arrival the Checker stopped at, by where their model sits: `Holder.lamp.neverLit`.
    package private(set) var broken: [String] = []

    /// Checks `top`, which takes `inputs` from outside. Nil while some member is one the composer cannot read yet.
    package init?<Top: _LinkedComposable>(_ top: Top, inputs: [Top._Input], maximumStates: Int) throws {
        guard let composition = LinkedComposition(composing: top, inputs: inputs) else { return nil }
        try self.init(composition, maximumStates: maximumStates)
    }

    init(_ composition: LinkedComposition, maximumStates: Int) throws {
        self.composition = composition
        guard assumptionsHold() else {
            verdict = .noInitialStates
            return
        }
        var checker = try Checker.Machine.makeMachine(configuration: .init(budget: maximumStates))
        var pending: [Verdict] = []
        var arrivals: [LinkedState] = []
        var current: LinkedState?
        var expanding = 0
        func send(_ action: Checker.Machine.Action) throws { pending += try checker.send(action) }
        func next() throws {
            guard !arrivals.isEmpty else {
                current = nil
                try send(expanding == 0 ? .initialsDone : .expanded(stopped: isStopped(expanding)))
                return
            }
            current = arrivals.removeFirst()
            let permitted = expanding == 0 || composition.allows(from: states[expanding - 1], to: current!)
            try send(.arrive(frozen: false, permitted: permitted))
        }
        func reached(_ number: Int) {
            if expanding == 0 { starts.insert(number) } else { edges.append((expanding, number)) }
        }
        try send(.start)
        while !pending.isEmpty {
            let output = pending.removeFirst()
            switch output {
            case .initialStates:
                arrivals = [composition.initial]
                try next()
            case .expand(let id):
                expanding = id.number
                arrivals = steps(of: expanding).map(\.to)
                try next()
            case .checkConstraint:
                let holds = composition.claims.filter { $0.kind == .constraint }
                    .allSatisfy { composition.holds($0, in: current!) }
                try send(.constraint(holds: holds))
            case .lookUpIdentity: try send(.identity(seen: numbers[current!] ?? 0, moved: false))
            case .probeTemporal, .temporal: try send(.probed)
            case .reachability: try send(.observedGoal(found: false))
            case .invariants:
                let broken = composition.claims
                    .filter { $0.kind == .invariant && !composition.holds($0, in: current!) }.map(\.name)
                if !broken.isEmpty { self.broken = broken }
                try send(.safety(violation: !broken.isEmpty))
            case .admitted(let id):
                states.append(current!)
                numbers[current!] = states.count
                precondition(states.count == id.number, "The composer numbers states as the Checker does.")
                reached(states.count)
                try next()
            case .retained:
                reached(numbers[current!] ?? 0)
                try next()
            case .skipped: try next()
            case .confirm(let from, let to):
                try send(.stepped(taken: steps(of: from.number).contains { $0.to == states[to.number - 1] }))
            case .broken(let found):
                verdict = output
                // The Checker's trace ends at the state before the arrival that broke the claim: add the arrival.
                states.append(current!)
                trace = found.path + [states.count]
            case .goal(let found), .deadlock(let found):
                verdict = output
                trace = found.path
            case .holds, .undecided, .noInitialStates, .checkerBug:
                verdict = output
            }
        }
    }

    /// Every `@Assumption` of every member holds of the start.
    private func assumptionsHold() -> Bool {
        composition.claims.filter { $0.kind == .assumption }.allSatisfy { composition.holds($0, in: composition.initial) }
    }

    /// Every step the composer finds from the state, in its order: turns, inputs from outside, deliveries.
    func steps(of state: Int) -> [(step: String, to: LinkedState)] {
        var refused: [Int] = []
        return composition.successors(of: states[state - 1], refused: &refused)
    }

    /// No step, and some process has not finished (`_finished`).
    private func isStopped(_ state: Int) -> Bool {
        steps(of: state).isEmpty && !composition.finished(states[state - 1])
    }

    /// The claims, by where their model sits, and their kinds.
    package var claims: [(name: String, kind: _LinkedClaimKind)] { composition.claims.map { ($0.name, $0.kind) } }

    /// Whether a `@Reachable` claim holds in some admitted state. Meaningful once the search has finished (`.holds`).
    package func reached(_ name: String) -> Bool {
        guard let claim = composition.claims.first(where: { $0.name == name }) else { return false }
        return states.contains { composition.holds(claim, in: $0) }
    }

    /// The temporal claims, which this run does not judge.
    package var temporalNotJudged: [String] {
        composition.claims.filter { [.eventually, .alwaysEventually, .eventuallyAlways, .leadsTo].contains($0.kind) }
            .map(\.name)
    }

    /// The state as the export writes it, field by field.
    package func fields(_ state: Int) -> [(name: String, value: String)] {
        composition.formal(states[state - 1]).fields.map { ($0.name, "\($0.value)") }
    }

    /// The name of the step from one state to the next, as the export writes it.
    package func move(from: Int, to: Int) -> String {
        steps(of: from).first { $0.to == states[to - 1] }?.step ?? "?"
    }

    /// The state, as the export writes it.
    func formal(_ state: Int) -> TLARecord { composition.formal(states[state - 1]) }

    package var stateCount: Int { states.count }
    package var edgeCount: Int { edges.count }
}

/// A machine `#check` explores through the composer (`LinkedCheck`) instead of its own steps.
package protocol _LinkedChecked {
    /// The check of the model from its one start, or nil when the composer can't take it.
    static func _linkedCheck(_ initial: [Self], maximumStates: Int) throws -> LinkedCheck?
}

extension SystemMachine: _LinkedChecked where Spec.Model: _LinkedComposable, Spec.Model._Input == Spec.Action {
    package static func _linkedCheck(_ initial: [Self], maximumStates: Int) throws -> LinkedCheck? {
        guard initial.count == 1, let start = initial.first else { return nil }
        // [dent] The inputs are the start's candidates, listed through the system machine's own part. A static list of
        // the model's inputs, written by the macro, replaces this, and the start is then the author's value as built.
        return try LinkedCheck(try start._systemModel(), inputs: try start.inputCandidates(), maximumStates: maximumStates)
    }
}
