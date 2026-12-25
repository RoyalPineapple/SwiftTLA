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

    /// Every `@Assumption` of every member holds of the start.
    func assumptionsHold() -> Bool {
        composition.claims.filter { $0.kind == .assumption }.allSatisfy { composition.holds($0, in: composition.initial) }
    }

    /// One start: the composer composes the author's own initial value. NEEDS: a model with several starts
    /// (`#anyOf` in a field's initial value) has no way to list them on the protocol (links thread).
    func initialStates() -> [Arrival] { [composition.initial] }

    /// Every step the composer finds, in its order: turns, then inputs from outside, then deliveries.
    func successors(of state: Int) -> [Arrival] { steps(of: state).map(\.to) }

    func steps(of state: Int) -> [(step: String, to: LinkedState)] {
        var refused: [Int] = []
        return composition.successors(of: states[state - 1], refused: &refused)
    }

    /// No step, and some member's process has not finished (`_finished`).
    func isStopped(_ state: Int) -> Bool { steps(of: state).isEmpty && !composition.finished(states[state - 1]) }

    /// Every `@ActionConstraint` of every member allows the step.
    func permitted(from state: Int?, to arrival: Arrival) -> Bool {
        state.map { composition.allows(from: states[$0 - 1], to: arrival) } ?? true
    }

    /// Every `@Constraint` of every member holds.
    func withinConstraint(_ arrival: Arrival) -> Bool {
        composition.claims.filter { $0.kind == .constraint }.allSatisfy { composition.holds($0, in: arrival) }
    }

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

    /// Every claim of every member, the top model's first, named by where the member sits (`_linkedClaims`).
    var claims: [LinkedSystemClaim] { composition.claims }

    /// An `@Invariant` that is false at the arrival.
    func breaks(_ claim: LinkedSystemClaim, at arrival: Arrival, level: Int) -> Bool {
        claim.kind == .invariant && !composition.holds(claim, in: arrival)
    }

    /// The admitted states where a claim's `Bool` holds: for `@LeadsTo`, the part it leads to, or with `from`, the part
    /// it starts from. Each temporal claim's parts, over the explored graph.
    func states(where claim: LinkedSystemClaim, from: Bool = false) -> Set<Int> {
        Set(states.indices.filter { index in
            from ? composition.from(claim, in: states[index]) ?? false : composition.holds(claim, in: states[index])
        }.map { $0 + 1 })
    }

    /// NEEDS: the shapes' claims are state claims; a temporal claim's broken safety part is judged on the graph
    /// (`states(where:)`), not on one step.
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
    /// The claims broken at the arrival the Checker stopped at.
    var broken: [String] = []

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
            case .invariants:
                let broken = self.model.claims.filter { self.model.breaks($0, at: current!, level: 0) }.map(\.name)
                if !broken.isEmpty { self.broken = broken }
                try send(.safety(violation: !broken.isEmpty))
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
    /// The shapes whose every model the composer can read: holders of `@Linked` members whose members await nothing,
    /// and holders of `@Owned` members. NEEDS: an owned holder's key and formal record still go
    /// through `_OwnedHolding` (the system machine).
    static let shapes: [AuthorModelShape] = [
        .init("T_L1_NLN", { T_L1_NLN() }, inputs: [.ring]),
        .init("T_L1_NNN", { T_L1_NNN() }, inputs: [.ring]),
        .init("T_L1_PNN", { T_L1_PNN() }, inputs: [.ring]),
        .init("WL_L1_NLN", { WL_L1_NLN() }, inputs: [.ring]),
        .init("WL_L1_NNN", { WL_L1_NNN() }, inputs: [.ring]),
        .init("WL_L1_PNN", { WL_L1_PNN() }, inputs: [.ring]),
        .init("T_L1_NLS", { T_L1_NLS() }, inputs: [.ring]),
        .init("T_L1_NNS", { T_L1_NNS() }, inputs: [.ring]),
        .init("T_L1_NON", { T_L1_NON() }, inputs: [.ring]),
        .init("T_L1_PLN", { T_L1_PLN() }, inputs: [.ring]),
        .init("T_L1_PLS", { T_L1_PLS() }, inputs: [.ring]),
        .init("T_L1_PNS", { T_L1_PNS() }, inputs: [.ring]),
        .init("T_L1_PON", { T_L1_PON() }, inputs: [.ring]),
        .init("WL_L1_NLS", { WL_L1_NLS() }, inputs: [.ring]),
        .init("WL_L1_NNS", { WL_L1_NNS() }, inputs: [.ring]),
        .init("WL_L1_NON", { WL_L1_NON() }, inputs: [.ring]),
        .init("WL_L1_PLN", { WL_L1_PLN() }, inputs: [.ring]),
        .init("WL_L1_PLS", { WL_L1_PLS() }, inputs: [.ring]),
        .init("WL_L1_PNS", { WL_L1_PNS() }, inputs: [.ring]),
        .init("WL_L1_PON", { WL_L1_PON() }, inputs: [.ring]),
        .init("T_O1_NNN", { T_O1_NNN() }, inputs: [.ring]),
        .init("T_O1_NON", { T_O1_NON() }, inputs: [.ring]),
        .init("T_O1_PNN", { T_O1_PNN() }, inputs: [.ring]),
        .init("WO_O1_NNN", { WO_O1_NNN() }, inputs: [.ring]),
        .init("WO_O1_NON", { WO_O1_NON() }, inputs: [.ring]),
        .init("WO_O1_PNN", { WO_O1_PNN() }, inputs: [.ring]),
    ]

    /// Linked shapes with a member the composer can't read yet (`_LinkWiring.unread`): it awaits, or it both says and sends.
    /// NEEDS: `_LinkedComposable` on those members (links thread). A shape that starts composing fails here, so it
    /// moves to `shapes`.
    static let unread: [AuthorModelShape] = [
        .init("T_L1_NOS", { T_L1_NOS() }, inputs: [.ring]),
        .init("T_L1_PLA", { T_L1_PLA() }, inputs: [.ring]),
        .init("T_L1_PNA", { T_L1_PNA() }, inputs: [.ring]),
        .init("T_L1_POA", { T_L1_POA() }, inputs: [.ring]),
        .init("T_L1_POS", { T_L1_POS() }, inputs: [.ring]),
        .init("WL_L1_NOS", { WL_L1_NOS() }, inputs: [.ring]),
        .init("WL_L1_PLA", { WL_L1_PLA() }, inputs: [.ring]),
        .init("WL_L1_PNA", { WL_L1_PNA() }, inputs: [.ring]),
        .init("WL_L1_POA", { WL_L1_POA() }, inputs: [.ring]),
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

    @Test("Each claim is named by where its model sits, and every @Reachable is reached", arguments: shapes)
    func claims(_ shape: AuthorModelShape) throws {
        let composition = try #require(shape.composition())
        let run = try AuthorModelRun(ComposedAuthorModel(composition), budget: 100_000)
        let names = run.model.claims.map(\.name)
        #expect(names.starts(with: ["\(shape.name).done", "\(shape.name).settles"]), "\(names)")
        for claim in run.model.claims where claim.kind == .reachable {
            #expect(!run.model.states(where: claim).isEmpty, "\(claim.name) is never reached")
        }
    }

    static let twins: [BrokenTwin] = [
        .init("T_L1_NLN_Broken", T_L1_NLN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NLN_Broken() },
        .init("T_L1_NNN_Broken", T_L1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NNN_Broken() },
        .init("T_L1_PNN_Broken", T_L1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_L1_PNN_Broken() },
        .init("WL_L1_NLN_Broken", WL_L1_NLN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NLN_Broken() },
        .init("WL_L1_NNN_Broken", WL_L1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NNN_Broken() },
        .init("WL_L1_PNN_Broken", WL_L1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_PNN_Broken() },
        .init("T_O1_NNN_Broken", T_O1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_O1_NNN_Broken() },
        .init("T_O1_NON_Broken", T_O1_NON_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_O1_NON_Broken() },
        .init("T_O1_PNN_Broken", T_O1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_O1_PNN_Broken() },
        .init("WO_O1_NNN_Broken", WO_O1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_NNN_Broken() },
        .init("WO_O1_NON_Broken", WO_O1_NON_Broken._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_NON_Broken() },
        .init("WO_O1_PNN_Broken", WO_O1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_PNN_Broken() },
        // A member's own claim, judged through its holder's value and named by where the member sits.
        .init("T_O1_MemberClaim_Broken", T_O1_MemberClaim_Broken._SwiftTLASystem.self, inputs: [.ring],
              claim: "m.neverRung") { T_O1_MemberClaim_Broken() },
    ]

    @Test("A broken invariant breaks in the Checker as it breaks in today's #check", arguments: twins)
    func brokenTwin(_ twin: BrokenTwin) throws {
        let composition = try #require(twin.composition(), "\(twin.name): a member the composer can't read")
        let run = try AuthorModelRun(ComposedAuthorModel(composition), budget: 100_000)
        let today = try twin.todaysTrace()
        let line = "\(twin.name): Checker \(run.verdict.map { "\($0)" } ?? "none"), broken \(run.broken), " +
            "trace \(run.trace.count); today trace \(today)"
        guard case .broken = run.verdict else { Issue.record("\(line)"); return }
        #expect(run.broken == ["\(twin.name).\(twin.claim)"], "\(line)")
        // The Checker's trace ends at the state before the arrival that broke the claim (Checker.Output.broken);
        // today's ends at that arrival.
        #expect(run.trace.count + 1 == today, "\(line)")
    }

    @Test("A shape with a member the composer can't read is not composed", arguments: unread)
    func notComposed(_ shape: AuthorModelShape) {
        #expect(shape.composition() == nil)
    }
}

/// A shape's broken twin (AuthorModelCheckFixtures), checked by the composed Checker and by today's search over the
/// system machine.
struct BrokenTwin: Sendable, CustomTestStringConvertible {
    let name: String
    /// The claim that breaks, as the holder names it.
    let claim: String
    let composition: @Sendable () -> LinkedComposition?
    /// The length of today's counterexample, in states.
    let todaysTrace: @Sendable () throws -> Int
    var testDescription: String { name }

    init<Top: _LinkedComposable, Spec: SystemSpecification>(
        _ name: String, _: Spec.Type, inputs: [Top._Action], claim: String = "neverHeard",
        _ top: @escaping @Sendable () -> Top
    ) where Top._Action: Sendable,
            Spec.Configuration == EmptyModelConfiguration, Spec.Property: CaseIterable {
        self.name = name
        self.claim = claim
        composition = { LinkedComposition(composing: top(), inputs: inputs.map(Top._linkedInput)) }
        todaysTrace = {
            typealias System = SystemMachine<Spec>
            let report = try CheckRequest<System>(name, checking: Set(System.Property.allCases), deadlock: nil,
                starts: { _ in .init(states: try System.initialMachines(copies: [:]), failures: []) })
                .checkReport(maximumStates: 100_000)
            guard case .counterexample(let counterexample) = report.outcome else { return -1 }
            return counterexample.trace.count
        }
    }
}
