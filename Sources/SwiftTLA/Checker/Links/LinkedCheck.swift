/// The composed `Checker` (Sources/EngineModels/Checker.swift) checking a composed model from the author's structs
/// alone: every question the Checker asks is answered by the composer (`LinkedComposition`), which runs each step in
/// place on the author's own value (`_take`, `_apply`). No second state type and no system machine. `#check` runs this
/// for a model whose process steps call or read an `@Owned` member; the shape tests run it for the composition shapes.
///
/// The run decides nothing: it hands the Checker's questions to the composer and the Checker's answer back. It judges
/// what the composer can answer today: invariants, `@Reachable` claims over a finished search, constraints, action
/// constraints, assumptions and stops. A temporal claim is left undecided (`temporalNotJudged`).
package struct LinkedCheck {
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

    /// How the check ended.
    package private(set) var ending: Ending = .checkerBug

    package private(set) var starts: Set<Int> = []
    package private(set) var edges: [(from: Int, to: Int)] = []
    /// The states of the finding's trace, from a start; for a broken claim, the arrival that broke it is the last.
    private(set) var traceStates: [LinkedState] = []
    package var traceLength: Int { traceStates.count }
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
            ending = .assumptionFails
            return
        }
        let invariants = composition.claims.filter { $0.kind == .invariant }
        // Temporal claims and goals are judged outside the Checker for now (`temporalNotJudged`, `reached`).
        var checker = try Checker.Machine.makeMachine(configuration: .init(
            budget: maximumStates, goals: 0, invariants: invariants.count, usesView: false, frozenFields: 0,
            shorterStops: false, temporalClaims: 0))
        var pending: [Checker.Machine.Output] = []
        var arrivals: [LinkedState] = []
        var current: LinkedState?
        var expanding = 0
        // The arrival whose invariants were asked last, and the ones it broke; each finding's, in order.
        var lastArrival: LinkedState?
        var lastBroken: [String] = []
        var findingArrivals: [LinkedState] = []
        var findingClaims: [[String]] = []
        var findingTraces: [Int: [LinkedState]] = [:]
        var stopTraces: [Int: [LinkedState]] = [:]
        var findings: Findings?
        func send(_ action: Checker.Machine.Action) throws { pending += try checker.send(action) }
        func next() throws {
            guard !arrivals.isEmpty else {
                current = nil
                guard expanding > 0 else { return try send(.initialsDone) }
                // A state with a move is never stopped; without one, it is stopped while some process can't finish.
                try send(.expanded(stoppedWithMoves: false, stoppedWithout: !composition.finished(states[expanding - 1])))
                return
            }
            current = arrivals.removeFirst()
            let permitted = expanding == 0 || composition.allows(from: states[expanding - 1], to: current!)
            try send(.arrive(changed: FieldSet(members: []), containsGoal: FieldSet(members: []), permitted: permitted))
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
            case .reachability: try send(.observedGoals(found: GoalSet(members: [])))
            case .invariants:
                let held = invariants.map { composition.holds($0, in: current!) }
                lastArrival = current
                lastBroken = zip(invariants, held).filter { !$0.1 }.map(\.0.name)
                try send(.safety(broken: InvariantSet(members: held.map { !$0 })))
            case .found:
                findingArrivals.append(lastArrival!)
                findingClaims.append(lastBroken)
            case .findings(let found):
                findings = found
                for number in 1..<found.sources.count + 1 where found.sources[number - 1] == 0 {
                    findingTraces[number] = [findingArrivals[number - 1]]
                }
            case .finding(let number, let path):
                findingTraces[number] = path.path.map { states[$0 - 1] } + [findingArrivals[number - 1]]
            case .stopped(let at, let path):
                stopTraces[at.number] = path.path.map { states[$0 - 1] }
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
            case .fairness:
                try send(.promised(fairness: Fairness(strong: [], takes: [], enabled: [])))
            case .temporalClaim, .temporalVerdict: break
            case .verdict(.broken, _):
                guard let findings else { break }
                if findings.lead == 0 {
                    ending = .stopped
                    traceStates = stopTraces[findings.leadStop] ?? []
                } else {
                    ending = .broken
                    traceStates = findingTraces[findings.lead] ?? []
                    broken = findingClaims[findings.lead - 1]
                }
            case .verdict(.holds, _): ending = .holds
            case .verdict(.undecided, _): ending = .stateLimit
            case .noInitialStates: ending = .assumptionFails
            case .checkerBug: ending = .checkerBug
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

    /// The trace's states, each field as the export writes it, with the name of the step into it (none for the start).
    package var traceSteps: [(step: String?, fields: [(name: String, value: String)])] {
        traceStates.indices.map { index in
            var refused: [Int] = []
            let step = index == 0 ? nil : composition.successors(of: traceStates[index - 1], refused: &refused)
                .first { $0.to == traceStates[index] }?.step ?? "?"
            return (step, composition.formal(traceStates[index]).fields.map { ($0.name, "\($0.value)") })
        }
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
