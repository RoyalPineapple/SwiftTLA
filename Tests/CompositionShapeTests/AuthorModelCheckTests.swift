@testable import SwiftTLA
import Testing

/// The questions the composed `Checker` (Sources/EngineModels/Checker.swift) asks the author's model
/// (project files engine-composition/author-model-interface.md), answered by the link composer over the one model
/// protocol (`_LinkedModel`, `_LinkedComposable`) and nothing else: no system machine.
///
/// Each answer the protocol cannot give yet is marked `NEEDS:` and returns the neutral value, the one that lets a
/// check that never asks for it give the same result: no claim, no constraint, nothing frozen, nothing stopped.
struct ComposedAuthorModel {
    typealias Arrival = LinkedState

    let composition: LinkedComposition
    /// The admitted states, numbered from 1 in the order they were admitted.
    private(set) var states: [LinkedState] = []
    private var numbers: [LinkedState: Int] = [:]

    init(_ composition: LinkedComposition) { self.composition = composition }

    // MARK: Exploring

    /// NEEDS: the model's `@Assumption`s, generated on `_LinkedComposable` (links thread).
    func assumptionsHold() -> Bool { true }

    /// One start: the composer composes the author's own initial value. NEEDS: a model with several starts
    /// (`#anyOf` in a field's initial value) has no way to list them on the protocol (links thread).
    func initialStates() -> [Arrival] { [composition.initial] }

    /// Every step the composer finds, in its order: turns, then inputs from outside, then deliveries.
    func successors(of state: Int) -> [Arrival] { steps(of: state).map(\.to) }

    func steps(of state: Int) -> [(step: String, to: LinkedState)] {
        var refused: [Int] = []
        return composition.successors(of: states[state - 1], refused: &refused)
    }

    /// NEEDS: whether every process of every member has finished (a generated `_finished` on `_LinkedModel`, links
    /// thread). Without it a state with no step can't be told apart from a finished one, so none is a deadlock.
    func isStopped(_ state: Int) -> Bool { false }

    /// NEEDS: the model's `@ActionConstraint`s over the step from a state to an arrival (links thread).
    func permitted(from state: Int?, to arrival: Arrival) -> Bool { true }

    /// NEEDS: the model's `@Constraint`s (links thread).
    func withinConstraint(_ arrival: Arrival) -> Bool { true }

    /// The seen table, by the composer's key (each member's `_linkedKey` and the mailboxes). NEEDS: views and
    /// symmetry (links thread for the marks, 672's Checker for applying them); without them the full state is the key.
    func identity(_ arrival: Arrival) -> Int { numbers[arrival] ?? 0 }

    /// NEEDS: the global freeze, which is a check option, not the model's (672's Checker).
    func frozen(_ arrival: Arrival) -> Bool { false }

    mutating func admit(_ arrival: Arrival) -> Int {
        states.append(arrival)
        numbers[arrival] = states.count
        return states.count
    }

    // MARK: Claims

    /// NEEDS: every claim of every model in the system, in declaration order, with its kind, its name and a way to
    /// evaluate it on a member's value (generated on `_LinkedComposable`, links thread). `breaks`,
    /// `probeTemporalSafety` and `states(where:)` follow from it.
    var claims: [String] { [] }
    func breaks(_ claim: String, at arrival: Arrival, level: Int) -> Bool { false }
    func probeTemporalSafety(from state: Int?, to arrival: Arrival) -> Bool { false }

    // MARK: Fairness

    /// NEEDS: each turn's and input's own fairness mark (`@Fair`, `@Fair(.strong)`, `@Unfair`). The protocol has one
    /// `_strong` per model, which can't say which steps are fair (links thread).

    // MARK: Replay

    func takes(from: Int, to: Int) -> Bool { successors(of: from).contains(states[to - 1]) }

    // MARK: Report text

    /// The state as the export writes it.
    func describe(_ state: Int) -> String { "\(composition.formal(states[state - 1]))" }

    /// The step's name as the export writes it. NEEDS: the authored location of the step (links thread).
    func describeMove(from: Int, to: Int) -> String {
        steps(of: from).first { $0.to == states[to - 1] }?.step ?? "?"
    }
}

/// The outer edge of the composed `Checker`, as Scratch/Composed/body.swift has it for today's machines, here over
/// `ComposedAuthorModel`: it passes the Checker's questions to the model and decides nothing.
struct AuthorModelRun {
    typealias Output = SwiftTLA.Checker.Machine.Output
    var model: ComposedAuthorModel
    var verdict: Output?
    var starts: Set<Int> = []
    var edges: [(from: Int, to: Int)] = []
    var trace: [Int] = []

    init(_ model: ComposedAuthorModel, budget: Int) throws {
        self.model = model
        var checker = try SwiftTLA.Checker.Machine.makeMachine(configuration: .init(budget: budget))
        var pending: [Output] = []
        var arrivals: [LinkedState] = []
        var current: LinkedState?
        var expanding = 0
        func send(_ action: SwiftTLA.Checker.Machine.Action) throws { pending += try checker.send(action) }
        func next() throws {
            guard !arrivals.isEmpty else {
                current = nil
                try send(expanding == 0 ? .initialsDone : .expanded(stopped: self.model.isStopped(expanding)))
                return
            }
            current = arrivals.removeFirst()
            try send(.arrive(frozen: self.model.frozen(current!),
                             permitted: self.model.permitted(from: expanding == 0 ? nil : expanding, to: current!)))
        }
        func reached(_ number: Int) {
            if expanding == 0 { starts.insert(number) } else { edges.append((expanding, number)) }
        }
        guard self.model.assumptionsHold() else { return }
        try send(.start)
        while !pending.isEmpty {
            let output = pending.removeFirst()
            switch output {
            case .initialStates:
                arrivals = self.model.initialStates()
                try next()
            case .expand(let id):
                expanding = id.number
                arrivals = self.model.successors(of: expanding)
                try next()
            case .checkConstraint: try send(.constraint(holds: self.model.withinConstraint(current!)))
            case .lookUpIdentity: try send(.identity(seen: self.model.identity(current!), moved: false))
            case .probeTemporal, .temporal:
                _ = self.model.probeTemporalSafety(from: expanding == 0 ? nil : expanding, to: current!)
                try send(.probed)
            case .reachability: try send(.observedGoal(found: false))
            case .invariants: try send(.safety(violation: self.model.claims.contains {
                self.model.breaks($0, at: current!, level: 0)
            }))
            case .admitted(let id):
                let number = self.model.admit(current!)
                precondition(number == id.number, "The model numbers states as the Checker does.")
                reached(number)
                try next()
            case .retained:
                reached(self.model.identity(current!))
                try next()
            case .skipped: try next()
            case .confirm(let from, let to): try send(.stepped(taken: self.model.takes(from: from.number, to: to.number)))
            case .broken(let found), .goal(let found), .deadlock(let found):
                verdict = output
                trace = found.path
            case .holds, .undecided, .noInitialStates, .checkerBug:
                verdict = output
            }
        }
    }

    /// The run's graph, observed as the shape tests observe TLC's (`ShapeGraph`).
    var graph: ShapeGraph {
        ShapeGraph(states: model.states.map { ShapeGraph.observe(composed: model.composition.formal($0)) },
                   starts: Set(starts.map { $0 - 1 }), edges: edges.map { ($0.from - 1, $0.to - 1) })
    }
}

extension ShapeGraph {
    /// A state as the composer writes it: the author's fields at any depth and the length of each mailbox that holds a
    /// message.
    static func observe(composed record: TLARecord) -> [String] {
        var found: [String] = []
        func collect(_ value: TLAValue, named name: String) {
            if name.hasSuffix("_inbox") || name.hasSuffix("_outbox") {
                if case .tuple(let items) = value, !items.isEmpty { found.append("queue=\(items.count)") }
                return
            }
            if case .record(let inner) = value {
                for field in inner.fields { collect(field.value, named: field.name) }
            } else if authorFields.contains(name) {
                found.append("\(name)=\(HeldValue(value).canonical)")
            }
        }
        for field in record.fields { collect(field.value, named: field.name) }
        return found.sorted()
    }
}

struct AuthorModelShape: Sendable, CustomTestStringConvertible {
    let name: String
    let composition: @Sendable () -> LinkedComposition?
    var testDescription: String { name }

    init<Top: _LinkedComposable>(_ name: String, _ top: @escaping @Sendable () -> Top, inputs: [Top._Action])
    where Top._Action: Sendable {
        self.name = name
        composition = { LinkedComposition(composing: top(), inputs: inputs.map(Top._linkedInput)) }
    }
}

@Suite("The composed Checker checks a composed model through the composer alone")
struct AuthorModelCheckTests {
    /// The shapes whose every model the composer can read: holders of `@Linked` members whose members say nothing back
    /// and await nothing. NEEDS: models holding `@Owned` members are `_LinkedModel` but not `_LinkedComposable` yet (no
    /// `_linkedKey`, `_linkedFormal`, `_compose`), so the composer can't compose them without the system machine.
    static let shapes: [AuthorModelShape] = [
        .init("T_L1_NLN", { T_L1_NLN() }, inputs: [.ring]),
        .init("T_L1_NNN", { T_L1_NNN() }, inputs: [.ring]),
        .init("T_L1_PNN", { T_L1_PNN() }, inputs: [.ring]),
        .init("WL_L1_NLN", { WL_L1_NLN() }, inputs: [.ring]),
        .init("WL_L1_NNN", { WL_L1_NNN() }, inputs: [.ring]),
        .init("WL_L1_PNN", { WL_L1_PNN() }, inputs: [.ring]),
    ]

    /// Linked shapes with a member the composer can't read yet (`_LinkWiring.unread`): it has outputs, sends or awaits.
    /// NEEDS: `_LinkedComposable` on those members (links thread). A shape that starts composing fails here, so it
    /// moves to `shapes`.
    static let unread: [AuthorModelShape] = [
        .init("T_L1_NLS", { T_L1_NLS() }, inputs: [.ring]),
        .init("T_L1_NNS", { T_L1_NNS() }, inputs: [.ring]),
        .init("T_L1_NON", { T_L1_NON() }, inputs: [.ring]),
        .init("T_L1_NOS", { T_L1_NOS() }, inputs: [.ring]),
        .init("T_L1_PLA", { T_L1_PLA() }, inputs: [.ring]),
        .init("T_L1_PLN", { T_L1_PLN() }, inputs: [.ring]),
        .init("T_L1_PLS", { T_L1_PLS() }, inputs: [.ring]),
        .init("T_L1_PNA", { T_L1_PNA() }, inputs: [.ring]),
        .init("T_L1_PNS", { T_L1_PNS() }, inputs: [.ring]),
        .init("T_L1_POA", { T_L1_POA() }, inputs: [.ring]),
        .init("T_L1_PON", { T_L1_PON() }, inputs: [.ring]),
        .init("T_L1_POS", { T_L1_POS() }, inputs: [.ring]),
        .init("WL_L1_NLS", { WL_L1_NLS() }, inputs: [.ring]),
        .init("WL_L1_NNS", { WL_L1_NNS() }, inputs: [.ring]),
        .init("WL_L1_NON", { WL_L1_NON() }, inputs: [.ring]),
        .init("WL_L1_NOS", { WL_L1_NOS() }, inputs: [.ring]),
        .init("WL_L1_PLA", { WL_L1_PLA() }, inputs: [.ring]),
        .init("WL_L1_PLN", { WL_L1_PLN() }, inputs: [.ring]),
        .init("WL_L1_PLS", { WL_L1_PLS() }, inputs: [.ring]),
        .init("WL_L1_PNA", { WL_L1_PNA() }, inputs: [.ring]),
        .init("WL_L1_PNS", { WL_L1_PNS() }, inputs: [.ring]),
        .init("WL_L1_POA", { WL_L1_POA() }, inputs: [.ring]),
        .init("WL_L1_PON", { WL_L1_PON() }, inputs: [.ring]),
        .init("WL_L1_POS", { WL_L1_POS() }, inputs: [.ring]),
    ]

    @Test("The Checker's graph is the composer's, today's #check's and TLC's", arguments: shapes)
    func sameGraph(_ shape: AuthorModelShape) throws {
        let composition = try #require(shape.composition(), "\(shape.name): a member the composer can't read")
        let run = try AuthorModelRun(ComposedAuthorModel(composition), budget: 100_000)
        let found = run.graph
        let explored = composition.explore()
        let today = try compiledShapes.first { $0.name == shape.name }.map { try $0.graph(nil) }
        let tlc = try ShapeFiles.golden(shape.name).map(ShapeGraph.init(held:))
        let line = """
            \(shape.name): verdict \(run.verdict.map { "\($0)" } ?? "none"); Checker \(found.states.count) states \
            \(found.edgeCount) edges; composer \(explored.states.count) states \(Set(explored.edges.map { "\($0.from)>\($0.to)" }).count) edges; \
            today \(today.map { "\($0.states.count) states \($0.edgeCount) edges" } ?? "-"); \
            TLC \(tlc.map { "\($0.states.count) states \($0.edgeCount) edges" } ?? "-")
            """
        #expect(run.verdict == .holds, "\(line)")
        #expect(found.states.count == explored.states.count, "\(line)")
        if let tlc { #expect(found.isIsomorphic(to: tlc), "\(line)") }
        if let today { #expect(found.isIsomorphic(to: today), "\(line)") }
    }

    @Test("A shape with a member the composer can't read is not composed", arguments: unread)
    func notComposed(_ shape: AuthorModelShape) {
        #expect(shape.composition() == nil)
    }
}
