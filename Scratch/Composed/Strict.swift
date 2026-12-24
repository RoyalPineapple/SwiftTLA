import Foundation
@testable import SwiftTLA
import SwiftTLAMacros

// The strict comparison. Every claim's verdict from today's full report against the composed Checker's, claim by
// claim. A claim either side leaves undecided is not a match. Beside it, planted-bug cases: small models with
// expectations worked out by hand, because both checkers share the author's successor and claim code, so their
// agreeing proves nothing there. Each case names the review's mutation it must catch (soundness/review-672).

/// What a check says, in words both checkers and a hand-worked expectation fill in.
struct ClaimTable: Equatable, CustomStringConvertible {
    /// Each selected claim's verdict, by name: "held", "violated" or "undecided". A goal is "reached" or
    /// "unreached". `deadlock` is "absent", "present" or "undecided" when deadlock is checked.
    var claims: [String: String] = [:]
    /// Counted only when every claim held, so the search had to finish.
    var states: Int?
    var edges: Int?
    /// The values along the counterexample, initial state first, the breaking state last.
    var trace: [String]?
    /// How many moves Replay confirmed with the author's code. Composed only.
    var confirms: Int?

    var undecided: [String] { claims.filter { $0.value == "undecided" }.map(\.key).sorted() }

    var description: String {
        var parts = claims.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        if let states, let edges { parts.append("\(states) states, \(edges) edges") }
        if let trace {
            // A long trace prints as its length and last state.
            parts.append(trace.count <= 6 ? "trace \(trace)" : "trace of \(trace.count) ending \(trace.last!)")
        }
        if let confirms { parts.append("\(confirms) replayed moves") }
        return parts.joined(separator: ", ")
    }

    /// Fields `expected` leaves nil are not compared.
    func meets(_ expected: ClaimTable) -> Bool {
        claims == expected.claims
            && (expected.states == nil || states == expected.states)
            && (expected.edges == nil || edges == expected.edges)
            && (expected.trace == nil || trace == expected.trace)
            && (expected.confirms == nil || confirms == expected.confirms)
    }
}

private func name<Machine: StateMachine>(_ property: Machine.Property, of _: Machine.Type) -> String {
    Machine.propertyDisplayNames[property] ?? String(describing: property)
}

/// Today's full report, claim by claim.
/// `report` is the scenario's own report, with its view and fairness, when there is one.
func todaysTable<Machine: StateMachine>(_ machines: [Machine], checking: ModelChecks<Machine.Property>, budget: Int,
                                       report: (() throws -> CheckReport<Machine>)? = nil,
                                       describe: (Machine.Snapshot) -> String) throws -> ClaimTable {
    let report = try report?() ?? CheckReport(initial: machines, checking: checking, maximumStates: budget, behavior: .specification,
        fairness: nil, search: (identity: .fullSnapshot, viewOperator: nil,
                                run: ReachabilityGraph.search(machines, maximumStates: budget)))
    let goals = Set(Machine.reachabilityProperties)
    var table = ClaimTable()
    for property in checking.properties {
        let observed = report.propertyResults[property]?.observed
        let goal = goals.contains(property)
        table.claims[name(property, of: Machine.self)] = switch observed {
        case .satisfied: goal ? "reached" : "held"
        case .violated: goal ? "unreached" : "violated"
        case nil: "undecided"
        }
    }
    if checking.checkDeadlock {
        table.claims["deadlock"] = switch report.deadlockResult?.observed {
        case .satisfied: "absent"
        case .violated: "present"
        case nil: "undecided"
        }
    }
    switch report.outcome {
    case .exhausted(let graph): (table.states, table.edges) = (graph.stateCount, graph.edgeCount)
    case .counterexample(let example): table.trace = example.trace.map { describe($0.state) }
    case .incomplete: break
    }
    return table
}

/// The composed Checker's verdict, claim by claim: invariants, goals and deadlock. Every temporal claim is undecided
/// until the Checker searches for them.
func composedTable<Machine: StateMachine>(_ machines: [Machine], checking: ModelChecks<Machine.Property>, budget: Int,
                                         identify: ((Machine, Int) throws -> AnyHashable)? = nil,
                                         describe: (Machine.Snapshot) -> String) throws -> ClaimTable {
    let run = try ComposedRun(machines, properties: checking.properties, budget: budget,
                              checkDeadlock: checking.checkDeadlock, identify: identify)
    let invariants = Set(Machine.invariantProperties)
    let violated = Set(run.violated.map { name($0, of: Machine.self) })
    var table = ClaimTable(confirms: run.confirms)
    var invariantVerdict: (String) -> String = { _ in "undecided" }
    var deadlock = "undecided"
    switch run.verdict {
    case "holds":
        invariantVerdict = { _ in "held" }
        deadlock = "absent"
        (table.states, table.edges) = (run.stored.count, run.edges)
    case "broken": invariantVerdict = { violated.contains($0) ? "violated" : "undecided" }
    case "deadlock": deadlock = "present"
    default: break
    }
    let goals = Machine.reachabilityProperties
    for property in checking.properties {
        let claim = name(property, of: Machine.self)
        if let goal = goals.firstIndex(of: property), let report = run.goals {
            table.claims[claim] = report.reached.members[goal] ? "reached" : report.searchedAll ? "unreached" : "undecided"
        } else {
            table.claims[claim] = invariants.contains(property) ? invariantVerdict(claim) : "undecided"
        }
    }
    if checking.checkDeadlock { table.claims["deadlock"] = deadlock }
    if !run.trace.isEmpty { table.trace = run.trace.map(describe) }
    return table
}

// MARK: - Planted-bug cases, each with its hand-worked expectation

/// From 0 the model can jump to any of 1...6, a layer of six states; from each of those it adds 10, and from 11...16
/// it starts again at 0. Everything holds and nothing stops. By hand: states 0, 1...6 and 11...16 = 13; moves
/// 6 + 6 + 6 = 18. A search that skips expanding every third state of a layer loses two states and four moves
/// (mutation M1a).
@TLAModel
struct PlantedWideLayer {
    private(set) var value = 0

    @Action mutating func spread(@In(1...6) to: Int) throws {
        try #when(value == 0)
        value = to
    }

    @Action mutating func lift() throws {
        try #when(value >= 1 && value <= 6)
        value += 10
    }

    @Action mutating func restart() throws {
        try #when(value >= 11)
        value = 0
    }

    @Invariant var belowTwenty: Bool { value < 20 }
}

/// Counts 0...12 with no way back. With a budget of 5 the check cannot finish. By hand: the invariant and deadlock
/// are undecided, never held (mutation M2: a state limit reported as holds).
@TLAModel
struct PlantedLimit {
    private(set) var value = 0

    @Action mutating func up() throws {
        try #when(value < 12)
        value += 1
    }

    @Invariant var belowThirteen: Bool { value < 13 }
}

/// From 0 the first move goes to 1, the second to 2, which breaks the invariant. By hand: violated, trace [0, 2]
/// (mutation M3: a violation on a source's second move dropped).
@TLAModel
struct PlantedSecondMove {
    private(set) var value = 0

    @Action mutating func first() throws {
        try #when(value == 0)
        value = 1
    }

    @Action mutating func second() throws {
        try #when(value == 0)
        value = 2
    }

    @Invariant var notTwo: Bool { value != 2 }
}

/// 0 → 1 → 2 → 3, and 3 breaks the invariant. By hand: violated, trace [0, 1, 2, 3], starting at the initial state
/// (mutation M5: a path from any state would be [2, 3]); Replay confirms the two moves up to the state before the
/// break (mutation M4: no replay confirms none).
@TLAModel
struct PlantedChain {
    private(set) var value = 0

    @Action mutating func up() throws {
        try #when(value < 3)
        value += 1
    }

    @Invariant var belowThree: Bool { value < 3 }
}

/// The review's F1 models: claims the composed Checker does not search yet. Today decides each; the composed Checker
/// must say undecided, never held. By hand, today's verdicts are in the expectation; the composed side is expected
/// to be undecided until temporal claims and goals are wired.
@TLAModel
struct PlantedLoopNeverThree {
    private(set) var count = 0

    @Fair @Action mutating func step() throws {
        count = (count + 1) % 3
    }

    @Eventually var reachesThree: Bool { count == 3 }
}

/// 0 → 1 → 2 → 3. By hand: `.always(count < 2)` fails at 2; 4 states, 3 moves.
@TLAModel
struct PlantedAlwaysBroken {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 3)
        count += 1
    }

    @Temporal var belowTwo: TemporalProperty { .always(count < 2) }
}

/// 0 → 1 → 2 → 3, but the constraint keeps the search from going on from 3. The behavior still reaches 3, so by hand
/// `.always(count < 3)` fails, on a state the search does not expand; 3 states are kept.
@TLAModel
struct PlantedAlwaysExcluded {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 3)
        count += 1
    }

    @Constraint var small: Bool { count <= 2 }
    @Temporal var belowThree: TemporalProperty { .always(count < 3) }
}

@TLAModel
struct PlantedUnreachedGoal {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 3)
        count += 1
    }

    @Reachable var seven: Bool { count == 7 }
}

/// 0 → 1 → … → 5, seen through a view of the value's parity. By hand: 0 is admitted, 1 is admitted, and 2 has the
/// view of 0 with another snapshot, so it moves onto state 0: its claims are not inspected and the edge is kept. The
/// search ends with 2 states and 2 moves, and `belowThree` holds, because no state past 1 is ever admitted.
@TLAModel
struct PlantedParityView {
    private(set) var value = 0

    @Action mutating func up() throws {
        try #when(value < 5)
        value += 1
    }

    @Invariant var belowThree: Bool { value < 3 }
    @StateView var parity: Int { value % 2 }
}

/// 0 → 1 → 2 → 3, seen through a view of `value / 2`, where the constraint turns away 1. By hand: with a view the
/// constraint comes before identity, so 1 is turned away and its claims inspected, and `belowOne` breaks there:
/// trace 0, 1. Looked up first, 1 would have moved onto state 0 unchecked and the claim would hold.
@TLAModel
struct PlantedViewConstraint {
    private(set) var value = 0

    @Action mutating func up() throws {
        try #when(value < 3)
        value += 1
    }

    @Constraint var skipsOne: Bool { value != 1 }
    @Invariant var belowOne: Bool { value < 1 }
    @StateView var half: Int { value / 2 }
}

/// Three lights that are turned on one at a time and all turned off together. The claims treat the lights alike, so
/// the check may swap them. By hand: swapped, a state is how many lights are on, so 4 states. Moves: 3 from none
/// (one admitted, two moved onto it), 2 from one light, 1 from two, and the reset from three: 7. Everything holds and
/// `allOn` is reached.
@TLAModel
struct PlantedSwappedLights {
    enum Light: String, CaseIterable, Hashable, Sendable {
        case red, green, blue
    }

    private(set) var on: Set<Light> = []

    @Action mutating func turnOn(_ light: Light) throws {
        try #when(!on.contains(light))
        on.insert(light)
    }

    @Action mutating func reset() throws {
        try #when(on.count == 3)
        on = []
    }

    @Invariant var atMostThree: Bool { on.count <= 3 }
    @Reachable var allOn: Bool { on.count == 3 }
    /// Checked on its own: it breaks at the second light, after a trace of none, one and two lights on.
    @Invariant var fewerThanTwo: Bool { on.count < 2 }
}

/// Counts the strict comparison's outcomes. A model matches only when both checkers decide every claim the same way;
/// agreeing on "undecided" is not a match.
struct StrictTally {
    var fullMatch = 0, agreeUndecided = 0, differ = 0

    var summary: String {
        "strict: \(fullMatch) match with every claim decided, \(agreeUndecided) agree but leave a claim undecided, "
            + "\(differ) differ"
    }

    /// `expected` is the hand-worked table, when there is one; `composedExpected` replaces it for the composed side
    /// where the composed Checker is known not to decide a claim yet.
    mutating func compare<Machine: StateMachine>(_ name: String, _ machines: [Machine],
                                                 checking: ModelChecks<Machine.Property>, budget: Int,
                                                 expected: ClaimTable? = nil, composedExpected: ClaimTable? = nil,
                                                 identify: ((Machine, Int) throws -> AnyHashable)? = nil,
                                                 report: (() throws -> CheckReport<Machine>)? = nil,
                                                 describe: (Machine.Snapshot) -> String = { "\($0)" }) throws {
        let today = try todaysTable(machines, checking: checking, budget: budget, report: report, describe: describe)
        let composed = try composedTable(machines, checking: checking, budget: budget, identify: identify,
                                         describe: describe)
        let todayOK = expected.map(today.meets) ?? true
        let composedOK = (composedExpected ?? expected).map(composed.meets) ?? true
        var agreed = composed
        agreed.confirms = nil
        let mark: String
        if !todayOK || !composedOK || agreed != today {
            differ += 1
            mark = "DIFFERS"
        } else if !composed.undecided.isEmpty {
            agreeUndecided += 1
            mark = "UNDECIDED"
        } else {
            fullMatch += 1
            mark = "matches"
        }
        guard mark != "matches" || expected != nil else { return }
        print("\(mark) \(name)"
            + (expected.map { "\n  by hand:  \($0)" } ?? "")
            + (composedExpected.map { "\n  composed by hand: \($0)" } ?? "")
            + "\n  today:    \(today)\(todayOK ? "" : "  <- not as worked by hand")"
            + "\n  composed: \(composed)\(composedOK ? "" : "  <- not as worked by hand")")
    }
}

/// The planted-bug cases alone.
enum PlantedCases {
    static func run(_ tally: inout StrictTally) throws {
        func compare<Machine: StateMachine>(_ name: String, _ machines: [Machine], budget: Int = 1_000,
                                            checkDeadlock: Bool = true, expected: ClaimTable,
                                            composedExpected: ClaimTable? = nil,
                                            describe: (Machine.Snapshot) -> String) throws {
            try tally.compare(name, machines,
                              checking: .init(properties: Set(Machine.Property.allCases), checkDeadlock: checkDeadlock),
                              budget: budget, expected: expected, composedExpected: composedExpected,
                              describe: describe)
        }
        // M1a
        try compare("PlantedWideLayer", [try PlantedWideLayer.Machine.makeMachine()],
                    expected: ClaimTable(claims: ["belowTwenty": "held", "deadlock": "absent"], states: 13, edges: 18),
                    describe: { "\($0.state.value)" })
        // M2
        try compare("PlantedLimit", [try PlantedLimit.Machine.makeMachine()], budget: 5,
                    expected: ClaimTable(claims: ["belowThirteen": "undecided", "deadlock": "undecided"]),
                    describe: { "\($0.state.value)" })
        // M3
        try compare("PlantedSecondMove", [try PlantedSecondMove.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["notTwo": "violated"], trace: ["0", "2"]),
                    describe: { "\($0.state.value)" })
        // M4, M5
        try compare("PlantedChain", [try PlantedChain.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["belowThree": "violated"], trace: ["0", "1", "2", "3"]),
                    composedExpected: ClaimTable(claims: ["belowThree": "violated"], trace: ["0", "1", "2", "3"], confirms: 2),
                    describe: { "\($0.state.value)" })
        func viewed<Machine: GeneratedModelMachine>(_ name: String, _ request: CheckRequest<Machine>,
                                                    expected: ClaimTable,
                                                    describe: @escaping (Machine.Snapshot) -> String) throws
            where Machine.Configuration == EmptyModelConfiguration {
            let machines = try request.initialMachines()
            try tally.compare(name, machines, checking: request.checking, budget: 1_000, expected: expected,
                              identify: { machine, level in
                                  AnyHashable(try request.formalIdentityProjection(of: machine.snapshot, using: machine,
                                                                                   atLevel: level))
                              },
                              report: { try request.checkReport(initial: machines, maximumStates: 1_000) },
                              describe: describe)
        }
        // VIEW
        try viewed("PlantedParityView", CheckRequest<PlantedParityView.Machine>("parity", checking: [.belowThree],
                                                                               view: "parity"),
                   expected: ClaimTable(claims: ["belowThree": "held", "deadlock": "absent"], states: 2, edges: 2),
                   describe: { "\($0.state.value)" })
        try viewed("PlantedViewConstraint", CheckRequest<PlantedViewConstraint.Machine>("half", checking: [.belowOne],
                                                                                       deadlock: nil, view: "half"),
                   expected: ClaimTable(claims: ["belowOne": "violated"], trace: ["0", "1"]),
                   describe: { "\($0.state.value)" })
        // Symmetry: a search with swaps is a view whose identity is the swapped state's canonical form.
        func swapped<Machine: GeneratedModelMachine>(_ name: String, _ request: CheckRequest<Machine>,
                                                     expected: ClaimTable,
                                                     describe: @escaping (Machine.Snapshot) -> String) throws
            where Machine.Configuration == EmptyModelConfiguration {
            let machines = try request.initialMachines()
            let safety = Set(Machine.invariantProperties + Machine.reachabilityProperties)
            guard let first = machines.first,
                  let plan = ValueSymmetryPlan(try first._valueSymmetryFacts(), checking: request.checking.properties,
                                               safety: safety),
                  let search = plan.searches.first, plan.searches.count == 1, plan.unswapped.isEmpty
            else { return print("FAILED \(name): the compiler found nothing to swap") }
            try tally.compare(name, machines, checking: request.checking, budget: 1_000, expected: expected,
                              identify: { machine, _ in
                                  AnyHashable(search.group.canonical(try machine.formalProjection(of: machine.snapshot)))
                              },
                              report: {
                                  try request.checkReport(initial: machines, maximumStates: 1_000, swapping: search.group)
                              },
                              describe: describe)
        }
        try swapped("PlantedSwappedLights",
                    CheckRequest<PlantedSwappedLights.Machine>("swapped", checking: [.atMostThree, .allOn]),
                    expected: ClaimTable(claims: ["atMostThree": "held", "allOn": "reached", "deadlock": "absent"],
                                         states: 4, edges: 7),
                    describe: { "\($0.state.on.count) on" })
        try swapped("PlantedSwappedLightsBreak",
                    CheckRequest<PlantedSwappedLights.Machine>("swappedBreak", checking: [.fewerThanTwo], deadlock: nil),
                    expected: ClaimTable(claims: ["fewerThanTwo": "violated"], trace: ["0 on", "1 on", "2 on"]),
                    describe: { "\($0.state.on.count) on" })
        // F1: claims the composed Checker does not search yet.
        try compare("PlantedLoopNeverThree", [try PlantedLoopNeverThree.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["reachesThree": "violated"]),
                    composedExpected: ClaimTable(claims: ["reachesThree": "undecided"]),
                    describe: { "\($0.state.count)" })
        try compare("PlantedAlwaysBroken", [try PlantedAlwaysBroken.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["belowTwo": "violated"], states: 4, edges: 3),
                    composedExpected: ClaimTable(claims: ["belowTwo": "undecided"]),
                    describe: { "\($0.state.count)" })
        try compare("PlantedAlwaysExcluded", [try PlantedAlwaysExcluded.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["belowThree": "violated"], states: 3),
                    composedExpected: ClaimTable(claims: ["belowThree": "undecided"]),
                    describe: { "\($0.state.count)" })
        try compare("PlantedUnreachedGoal", [try PlantedUnreachedGoal.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["seven": "unreached"], states: 4, edges: 3),
                    describe: { "\($0.state.count)" })
    }
}
