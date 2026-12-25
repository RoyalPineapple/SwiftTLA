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
    /// For each broken temporal claim, the length of its behavior: path + loop. Composed only.
    var lassos: [String: String] = [:]

    var undecided: [String] { claims.filter { $0.value == "undecided" }.map(\.key).sorted() }

    var description: String {
        var parts = claims.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        if let states, let edges { parts.append("\(states) states, \(edges) edges") }
        if let trace {
            // A long trace prints as its length and last state.
            parts.append(trace.count <= 6 ? "trace \(trace)" : "trace of \(trace.count) ending \(trace.last!)")
        }
        if let confirms { parts.append("\(confirms) replayed moves") }
        if !lassos.isEmpty { parts.append("behaviors \(lassos.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" })") }
        return parts.joined(separator: ", ")
    }

    /// Fields `expected` leaves nil are not compared.
    func meets(_ expected: ClaimTable) -> Bool {
        claims == expected.claims
            && (expected.states == nil || states == expected.states)
            && (expected.edges == nil || edges == expected.edges)
            && (expected.trace == nil || trace == expected.trace)
            && (expected.confirms == nil || confirms == expected.confirms)
            && (expected.lassos.isEmpty || lassos == expected.lassos)
    }
}

/// The claim's own name: display labels can be shared by several claims.
private func name<Machine: StateMachine>(_ property: Machine.Property, of _: Machine.Type) -> String {
    String(describing: property)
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
                                         fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]? = nil,
                                         describe: (Machine.Snapshot) -> String) throws -> ClaimTable {
    let run = try ComposedRun(machines, properties: checking.properties, budget: budget,
                              checkDeadlock: checking.checkDeadlock, identify: identify, freeze: checking.globalFreeze,
                              fairness: fairness)
    let invariants = Set(Machine.invariantProperties)
    let violated = Set(run.broken.map { name($0, of: Machine.self) })
    let searchedAll = run.goals?.searchedAll ?? false
    var table = ClaimTable(confirms: run.confirms)
    // Exploring goes on past what it finds: an invariant no finding broke held if every state was explored.
    let invariantVerdict: (String) -> String = { violated.contains($0) ? "violated" : searchedAll ? "held" : "undecided" }
    let deadlock = (run.findings?.stop ?? 0) != 0 ? "present" : searchedAll ? "absent" : "undecided"
    if searchedAll && run.findings?.lead == 0 && run.findings?.leadStop == 0 {
        (table.states, table.edges) = (run.stored.count, run.edges)
    }
    let goals = Machine.reachabilityProperties
    for property in checking.properties {
        let claim = name(property, of: Machine.self)
        if let status = run.temporal[property] {
            table.claims[claim] = status == .satisfied ? "held" : status == .violated ? "violated" : "undecided"
            if let trace = run.temporalTraces[property] {
                // The behavior must be one the graph has: from a start, move by move, and the loop back to its start.
                let graph = run.temporalGraph
                let moves = { (from: Int, to: Int) in
                    (graph.offsets[from - 1]..<graph.offsets[from]).contains { graph.targets[$0] == to }
                }
                let walk = trace.path + trace.loop
                let follows = (1..<walk.count).allSatisfy { step in
                    moves(walk[step - 1], walk[step]) || (step == walk.count - 1 && trace.loop.count == 1
                                                          && walk[step] == walk[step - 1])
                }
                let closes = trace.loop.isEmpty || trace.loop.last == trace.path.last
                if !graph.initial.contains(trace.path[0]) || !follows || !closes {
                    table.claims[claim] = "violated with a behavior the graph doesn't have"
                }
                table.lassos[claim] = "\(trace.path.count) + \(trace.loop.count)"
            }
        } else if let goal = goals.firstIndex(of: property), let report = run.goals {
            table.claims[claim] = report.reached.members[goal] ? "reached" : report.searchedAll ? "unreached" : "undecided"
        } else {
            table.claims[claim] = invariants.contains(property) ? invariantVerdict(claim) : "undecided"
        }
    }
    if checking.checkDeadlock { table.claims["deadlock"] = deadlock }
    if !run.trace.isEmpty { table.trace = run.trace.map { describe($0.snapshot) } }
    return table
}

// MARK: - Planted-bug cases, each with its hand-worked expectation

/// A process that chooses phase 1 or 2 and then finishes only from phase 1, held by an owner whose invariant says the
/// process never finishes. By hand: level 2 has phase 1 and phase 2. Expanding phase 1 reaches phase 3, which breaks
/// the invariant with a trace of three states. Phase 2, later in the same level, has no move while its process is
/// unfinished: a stop with a trace of two, so with deadlock checked the stop is the finding (today's checker's
/// shorter-stop rule, RootShortestStopTests). Without deadlock checking the violation stands.
@TLAModel
struct PlantedShorterStopProcess {
    private(set) var phase = 0

    @Process private static func run() async throws {
        try await choose()
        try await finish()
    }

    @Step private mutating func choose() throws {
        let branch = try #oneOf(1...2)
        phase = branch
    }

    @Step private mutating func finish() throws {
        try #when(phase == 1)
        phase = 3
    }
}

@TLAModel
struct PlantedShorterStop {
    @Owned private(set) var job = PlantedShorterStopProcess()

    @Invariant var neverFinished: Bool { job.phase != 3 }
}

/// A global freeze on `bins` when it holds 1. Moves: `fill` sets x to 1 from the start; `tick` counts steps to 2;
/// `bump` sets x from 1 to 2; `rest` loops once steps reach 2. By hand: `fill` reaches x1 s0 at level 2, so from
/// level 3 on `bins` is frozen and every `bump` is turned away. States x0/x1 by s0...s2 = 6; moves fill, tick from
/// x0 s0, tick from x1 s0, x0 s1, x1 s1, and rest from x0 s2, x1 s2 = 7. `neverTwo` holds; without the freeze it breaks.
@TLAModel
struct PlantedFreeze {
    private(set) var bins: [String: Int] = ["x": 0]
    private(set) var steps = 0

    @Action mutating func fill() throws {
        try #when(bins["x"] == 0 && steps == 0)
        bins["x"] = 1
    }

    @Action mutating func tick() throws {
        try #when(steps < 2)
        steps += 1
    }

    @Action mutating func bump() throws {
        try #when(bins["x"] == 1)
        bins["x"] = 2
    }

    @Action mutating func rest() throws {
        try #when(steps == 2)
        steps = 2
    }

    @Invariant var neverTwo: Bool { bins["x"] != 2 }
}

/// As `PlantedFreeze`, but x1 can only `bump`. By hand: x1 s0 arrives at level 2 and freezes `bins`; at level 3 its
/// only move is turned away, so it has no move left and is stuck: trace x0 s0, x1 s0. A checker that counts a frozen
/// move as a move misses the stop; x0 s0 itself is never stuck (it can tick).
@TLAModel
struct PlantedFreezeStop {
    private(set) var bins: [String: Int] = ["x": 0]
    private(set) var steps = 0

    @Action mutating func fill() throws {
        try #when(bins["x"] == 0 && steps == 0)
        bins["x"] = 1
    }

    @Action mutating func tick() throws {
        try #when(bins["x"] == 0)
        steps = (steps + 1) % 2
    }

    @Action mutating func bump() throws {
        try #when(bins["x"] == 1)
        bins["x"] = 2
    }
}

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

/// 0 → 1 → 2, then nothing. By hand: no fairness, so a behavior may stutter at 0 for ever: `reachesTwo` is violated.
@TLAModel
struct PlantedUnfairEventually {
    private(set) var count = 0

    @Action mutating func step() throws {
        try #when(count < 2)
        count += 1
    }

    @Eventually var reachesTwo: Bool { count == 2 }
}

/// As `PlantedUnfairEventually` with `step` fair. By hand: at 0 and 1 `step` stays on, so it must be taken; at 2 the
/// behavior stutters with the goal true: `reachesTwo` holds.
@TLAModel
struct PlantedFairEventually {
    private(set) var count = 0

    @Fair @Action mutating func step() throws {
        try #when(count < 2)
        count += 1
    }

    @Eventually var reachesTwo: Bool { count == 2 }
}

/// `toggle` (fair) flips `phase` for ever; `finish` works only at phase 0, with weak fairness. By hand: the loop
/// phase 0, 1, 0, ... never keeps `finish` on, so weak fairness allows it without finishing: `finishes` is violated.
@TLAModel
struct PlantedWeakFinish {
    private(set) var phase = 0
    private(set) var done = false

    @Fair @Action mutating func toggle() throws {
        phase = 1 - phase
    }

    @Fair @Action mutating func finish() throws {
        try #when(phase == 0 && !done)
        done = true
    }

    @Eventually var finishes: Bool { done }
}

/// As `PlantedWeakFinish` with `finish` strongly fair. By hand: on the loop `finish` is on infinitely often, so it
/// must be taken: `finishes` holds.
@TLAModel
struct PlantedStrongFinish {
    private(set) var phase = 0
    private(set) var done = false

    @Fair @Action mutating func toggle() throws {
        phase = 1 - phase
    }

    @Fair(.strong) @Action mutating func finish() throws {
        try #when(phase == 0 && !done)
        done = true
    }

    @Eventually var finishes: Bool { done }
}

/// 0 → 1 → 2, fair, then stutter at 2. By hand: the goal `count == 1` is false at 0 and 2, and the only place a
/// behavior can stay for ever is 2, which comes after 1: every behavior passes 1, so `passesOne` holds. A check that
/// looks for the loop without asking that the way there stays away from the goal says violated.
@TLAModel
struct PlantedLoopAfterGoal {
    private(set) var count = 0

    @Fair @Action mutating func step() throws {
        try #when(count < 2)
        count += 1
    }

    @Eventually var passesOne: Bool { count == 1 }
}

/// 0 → 1, fair, then no move at all. By hand: the behavior stays at 1 for ever (stuttering), where `count == 2` is
/// false: `reachesTwo` is violated. A check without stutter moves finds no loop and says it holds.
@TLAModel
struct PlantedStopShort {
    private(set) var count = 0

    @Fair @Action mutating func step() throws {
        try #when(count < 1)
        count += 1
    }

    @Eventually var reachesTwo: Bool { count == 2 }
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

/// The answers the composed Checker gives where today's checker, which ends at its first finding, leaves a claim
/// undecided, each one checked outside both checkers: TLC with `-continue` on the exported module (one run per
/// temporal claim, constants as in the scenario), or by hand for the scratch models. An extra answer not listed here,
/// and not in the case's hand-worked table, is a difference.
let confirmedElsewhere: [String: [String: String]] = [
    // By hand (body.swift's scratch models).
    "ComposedCountToThree": ["deadlock": "absent"],
    "ComposedStuckCounter": ["withinTwo": "held"],
    "ComposedActionConstrained": ["deadlock": "absent"],
    "ComposedManyStarts": ["deadlock": "present"],
    "ComposedGrid": ["inside": "held"],
    // TLC -continue.
    "ConfiguredCounter/deadlocksAtFour": ["Bounded": "held", "OrderedCopy": "held", "__pcal_assert_0": "held"],
    "ConstantStateClaims/Enabled": ["absentWitness": "unreached", "deadlock": "absent", "trueInvariant": "held"],
    "ConstantStateClaims/Disabled": ["absentWitness": "unreached", "configuredWitness": "unreached",
                                     "deadlock": "absent", "trueInvariant": "held"],
    "LabelledPropertyClaims/All": ["always": "held", "deadlock": "absent", "eventually": "violated",
                                   "recurring": "held", "response": "held", "stable": "held"],
    "ParameterizedAtomicSteps/Empty": ["__step_assert_select_0": "held", "__step_assert_transfer_0": "held",
                                       "ordered": "held"],
    "ConfiguredDictionaryValues/Empty": ["hasCapacity": "held", "sameKey": "held", "total": "held"],
    "ConfiguredDictionaryValues/typedEmpty": ["hasCapacity": "held", "sameKey": "held", "total": "held"],
    "RefinementScenarioCounter/unitSteps": ["UnitSteps": "held", "bounded": "held"],
    "RefinementScenarioCounter/skippedStep": ["UnitSteps": "violated", "bounded": "held"],
    "ParameterizedRefinementCounter/limitOne": ["Refines": "held"],
    "ParameterizedRefinementCounter/limitTwo": ["Refines": "held"],
    "SelectedChecksModel/All": ["Safe": "held", "StaysZero": "violated", "deadlock": "present"],
]

/// Claims today's checker gets wrong, with its wrong answer; TLC on the exported module gives the right one.
let todayWrong: [String: [String: String]] = [
    "PlantedConstrainedRefinement": ["refines": "held"],
]

/// Counts the strict comparison's outcomes. A model matches only when both checkers decide every claim the same way;
/// agreeing on "undecided" is not a match.
struct StrictTally {
    var fullMatch = 0, agreeUndecided = 0, differ = 0, decidesMore = 0

    var summary: String {
        "strict: \(fullMatch) match with every claim decided, \(decidesMore) match where today decides and the "
            + "composed Checker decides every claim, \(agreeUndecided) agree but leave a claim undecided, \(differ) differ"
    }

    /// `expected` is the hand-worked table, when there is one; `composedExpected` replaces it for the composed side
    /// where the composed Checker is known not to decide a claim yet.
    mutating func compare<Machine: StateMachine>(_ name: String, _ machines: [Machine],
                                                 checking: ModelChecks<Machine.Property>, budget: Int,
                                                 expected: ClaimTable? = nil, composedExpected: ClaimTable? = nil,
                                                 identify: ((Machine, Int) throws -> AnyHashable)? = nil,
                                                 report: (() throws -> CheckReport<Machine>)? = nil,
                                                 // A state is compared by its hash: equal sets can print their members in different orders.
                                                 fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]? = nil,
                                                 describe: (Machine.Snapshot) -> String = { "#\($0.hashValue)" }) throws {
        let today = try todaysTable(machines, checking: checking, budget: budget, report: report, describe: describe)
        let composed = try composedTable(machines, checking: checking, budget: budget, identify: identify,
                                         fairness: fairness, describe: describe)
        let todayOK = expected.map(today.meets) ?? true
        let composedOK = (composedExpected ?? expected).map(composed.meets) ?? true
        var agreed = composed
        agreed.confirms = nil
        agreed.lassos = [:]
        // Claims today's checker leaves undecided because it ends at its first finding: the composed Checker goes
        // on and decides them. They are listed to check by hand or with TLC, and compared as undecided.
        let more = today.claims.filter { $0.value == "undecided" && agreed.claims[$0.key] != "undecided" }
            .map(\.key).sorted()
        for claim in more { agreed.claims[claim] = "undecided" }
        // A claim today's checker is known to get wrong (TLC says otherwise) compares as today's answer when the
        // composed Checker gives the right one.
        for (claim, wrong) in todayWrong[name] ?? [:]
            where today.claims[claim] == wrong && composedExpected?.claims[claim] == composed.claims[claim] {
            agreed.claims[claim] = wrong
        }
        // Each extra answer must be one TLC or the hand-worked table gave; any other is a difference.
        let unconfirmed = more.filter { claim in
            (composedExpected ?? expected)?.claims[claim] != composed.claims[claim]
                && confirmedElsewhere[name]?[claim] != composed.claims[claim]
        }
        let mark: String
        if !unconfirmed.isEmpty {
            differ += 1
            mark = "DIFFERS (no TLC or hand answer for \(unconfirmed.map { "\($0)=\(composed.claims[$0]!)" }.joined(separator: ", ")))"
        } else if !todayOK || !composedOK || agreed != today {
            differ += 1
            mark = "DIFFERS"
        } else if !composed.undecided.isEmpty {
            agreeUndecided += 1
            mark = "UNDECIDED"
        } else if !more.isEmpty {
            decidesMore += 1
            mark = "DECIDES MORE (\(more.map { "\($0)=\(composed.claims[$0]!)" }.joined(separator: ", ")))"
        } else {
            fullMatch += 1
            mark = "matches"
        }
        guard mark != "matches" || expected != nil || ProcessInfo.processInfo.environment["VERBOSE"] != nil else { return }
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
            if StructSide.on { return StructSide.compare(name, machines, budget: budget) }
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
                                                    expected: ClaimTable, composedExpected: ClaimTable? = nil,
                                                    describe: @escaping (Machine.Snapshot) -> String) throws
            where Machine.Configuration == EmptyModelConfiguration {
            let machines = try request.initialMachines()
            try tally.compare(name, machines, checking: request.checking, budget: 1_000, expected: expected,
                              composedExpected: composedExpected,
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
        // Global freeze
        func frozen<Machine: GeneratedModelMachine>(_ name: String, _ request: CheckRequest<Machine>,
                                                    expected: ClaimTable,
                                                    describe: @escaping (Machine.Snapshot) -> String) throws
            where Machine.Configuration == EmptyModelConfiguration {
            let machines = try request.initialMachines()
            try tally.compare(name, machines, checking: request.checking, budget: 1_000, expected: expected,
                              report: { try request.checkReport(initial: machines, maximumStates: 1_000) },
                              describe: describe)
        }
        try frozen("PlantedFreeze",
                   CheckRequest<PlantedFreeze.Machine>("freeze", checking: [.neverTwo],
                       freezing: try FreezeOnFirstHit<PlantedFreeze.State>([\.bins], whenContaining: 1)),
                   expected: ClaimTable(claims: ["neverTwo": "held", "deadlock": "absent"], states: 6, edges: 7),
                   describe: { "x\($0.state.bins["x"] ?? -1) s\($0.state.steps)" })
        try frozen("PlantedFreezeStop",
                   CheckRequest<PlantedFreezeStop.Machine>("freezeStop", checking: [],
                       freezing: try FreezeOnFirstHit<PlantedFreezeStop.State>([\.bins], whenContaining: 1)),
                   expected: ClaimTable(claims: ["deadlock": "present"], trace: ["x0 s0", "x1 s0"]),
                   describe: { "x\($0.state.bins["x"] ?? -1) s\($0.state.steps)" })
        // Shorter stop
        // A state prints as its process's phase.
        let starts = try PlantedShorterStop.Machine.initialMachines()
        var phases: [PlantedShorterStop.Machine.Snapshot: Int] = [:]
        var frontier = starts
        while let machine = frontier.popLast() {
            guard phases[machine.snapshot] == nil else { continue }
            phases[machine.snapshot] = try machine._systemModel().job.phase
            frontier += try machine.successors().map(\.machine)
        }
        // Today's checker ends at the stop. The composed Checker goes on: phase 3 breaks the invariant, as below.
        try compare("PlantedShorterStop", starts,
                    expected: ClaimTable(claims: ["neverFinished": "undecided", "deadlock": "present"],
                                         trace: ["0", "2"]),
                    composedExpected: ClaimTable(claims: ["neverFinished": "violated", "deadlock": "present"],
                                                 trace: ["0", "2"]),
                    describe: { phases[$0].map { "\($0)" } ?? "?" })
        try compare("PlantedShorterStopUnchecked", starts, checkDeadlock: false,
                    expected: ClaimTable(claims: ["neverFinished": "violated"], trace: ["0", "1", "3"]),
                    describe: { phases[$0].map { "\($0)" } ?? "?" })
        try swapped("PlantedSwappedLights",
                    CheckRequest<PlantedSwappedLights.Machine>("swapped", checking: [.atMostThree, .allOn]),
                    expected: ClaimTable(claims: ["atMostThree": "held", "allOn": "reached", "deadlock": "absent"],
                                         states: 4, edges: 7),
                    describe: { "\($0.state.on.count) on" })
        try swapped("PlantedSwappedLightsBreak",
                    CheckRequest<PlantedSwappedLights.Machine>("swappedBreak", checking: [.fewerThanTwo], deadlock: nil),
                    expected: ClaimTable(claims: ["fewerThanTwo": "violated"], trace: ["0 on", "1 on", "2 on"]),
                    describe: { "\($0.state.on.count) on" })
        // Temporal claims (review F1), and planted liveness bugs.
        func live<Machine: StateMachine>(_ name: String, _ machine: Machine, expected: [String: String]) throws {
            try compare(name, [machine], checkDeadlock: false, expected: ClaimTable(claims: expected),
                        describe: { "\($0)" })
        }
        // A missing fairness mark: without @Fair the count may stop at 0 for ever; with it, it reaches 2.
        try live("PlantedUnfairEventually", try PlantedUnfairEventually.Machine.makeMachine(),
                 expected: ["reachesTwo": "violated"])
        try live("PlantedFairEventually", try PlantedFairEventually.Machine.makeMachine(),
                 expected: ["reachesTwo": "held"])
        // Ignored strong fairness: `finish` is on only every other state, so weak fairness lets the toggle loop for
        // ever without it; strong fairness forces it.
        try live("PlantedWeakFinish", try PlantedWeakFinish.Machine.makeMachine(), expected: ["finishes": "violated"])
        try live("PlantedStrongFinish", try PlantedStrongFinish.Machine.makeMachine(), expected: ["finishes": "held"])
        // A loop in the wrong component: the only loop where the goal is false comes after the goal.
        try live("PlantedLoopAfterGoal", try PlantedLoopAfterGoal.Machine.makeMachine(), expected: ["passesOne": "held"])
        // Stuttering at the end: the model stops at 1 and stays there for ever, so it never reaches 2.
        try live("PlantedStopShort", try PlantedStopShort.Machine.makeMachine(), expected: ["reachesTwo": "violated"])
        try compare("PlantedLoopNeverThree", [try PlantedLoopNeverThree.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["reachesThree": "violated"]),
                    describe: { "\($0.state.count)" })
        try compare("PlantedAlwaysBroken", [try PlantedAlwaysBroken.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["belowTwo": "violated"], states: 4, edges: 3),
                    describe: { "\($0.state.count)" })
        try compare("PlantedAlwaysExcluded", [try PlantedAlwaysExcluded.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["belowThree": "violated"], states: 3),
                    describe: { "\($0.state.count)" })
        // The review's smallest witnesses for the mutants the cases above miss (PlantedLiveness.swift).
        try live("PlantedTriggerAtStart", try PlantedTriggerAtStart.Machine.makeMachine(),
                 expected: ["zeroLeadsToOne": "violated"])
        try live("PlantedTriggerLater", try PlantedTriggerLater.Machine.makeMachine(),
                 expected: ["oneLeadsToTwo": "violated"])
        try live("PlantedSwapForEver", try PlantedSwapForEver.Machine.makeMachine(),
                 expected: ["settlesAtOne": "violated"])
        try live("PlantedStrongRetry", try PlantedStrongRetry.Machine.makeMachine(), expected: ["finishes": "violated"])
        try live("PlantedSelfLoopTake", try PlantedSelfLoopTake.Machine.makeMachine(), expected: ["reachesZero": "held"])
        // Under a view a liveness or `always` claim is never held: the view's graph can hide what breaks it.
        try viewed("PlantedViewSpin", CheckRequest<PlantedViewSpin.Machine>("spin", checking: [.reaches], deadlock: nil,
                                                                           view: "phaseOnly"),
                   expected: ClaimTable(claims: ["reaches": "undecided"]), describe: { "\($0.state.phase)" })
        try viewed("PlantedViewHidden", CheckRequest<PlantedViewHidden.Machine>("hidden", checking: [.staysLow],
                                                                               deadlock: nil, view: "nothing"),
                   expected: ClaimTable(claims: ["staysLow": "undecided"]), describe: { "\($0.state.junk)" })
        // The budget: a finding on the arrival past it is kept (R1), and a budget inside the first finding's level
        // still asks the level whether it stops (R2). Today's checker ends at its first finding.
        try compare("PlantedBreakPastLimit", [try PlantedBreakPastLimit.Machine.makeMachine()], budget: 1,
                    checkDeadlock: false, expected: ClaimTable(claims: ["belowOne": "violated"], trace: ["0", "1"]),
                    describe: { "\($0.state.value)" })
        let stopStarts = try PlantedStopPastLimit.Machine.initialMachines()
        var stopPhases: [PlantedStopPastLimit.Machine.Snapshot: Int] = [:]
        var stopFrontier = stopStarts
        while let machine = stopFrontier.popLast() {
            guard stopPhases[machine.snapshot] == nil else { continue }
            stopPhases[machine.snapshot] = try machine._systemModel().job.phase
            stopFrontier += try machine.successors().map(\.machine)
        }
        for budget in [6, 1_000] {
            // Today's checker ends at the first finding, so it leaves the invariant undecided.
            try compare("PlantedStopPastLimit/\(budget)", stopStarts, budget: budget,
                        expected: ClaimTable(claims: ["neverThree": "undecided", "deadlock": "present"],
                                             trace: ["0", "5"]),
                        composedExpected: ClaimTable(claims: ["neverThree": "violated", "deadlock": "present"],
                                                     trace: ["0", "5"]),
                        describe: { stopPhases[$0].map { "\($0)" } ?? "?" })
        }
        // The first finding is itself the arrival past the budget: its level is still asked whether it stops (R2b).
        let firstStarts = try PlantedFirstFindingPastLimit.Machine.initialMachines()
        var firstPhases: [PlantedFirstFindingPastLimit.Machine.Snapshot: Int] = [:]
        var firstFrontier = firstStarts
        while let machine = firstFrontier.popLast() {
            guard firstPhases[machine.snapshot] == nil else { continue }
            firstPhases[machine.snapshot] = try machine._systemModel().job.phase
            firstFrontier += try machine.successors().map(\.machine)
        }
        try compare("PlantedFirstFindingPastLimit", firstStarts, budget: 3,
                    expected: ClaimTable(claims: ["neverThree": "undecided", "deadlock": "present"], trace: ["0", "5"]),
                    composedExpected: ClaimTable(claims: ["neverThree": "violated", "deadlock": "present"],
                                                 trace: ["0", "5"]),
                    describe: { firstPhases[$0].map { "\($0)" } ?? "?" })
        // Under a view an edge's action is the first arrival's: a loop judged fair may not be (G1).
        try viewed("PlantedViewLabel", CheckRequest<PlantedViewLabel.Machine>("label", checking: [.reaches],
                                                                             deadlock: nil, view: "folded"),
                   expected: ClaimTable(claims: ["reaches": "undecided"]),
                   describe: { "\($0.state.p)\($0.state.k)\($0.state.j)" })
        // Refinement with fairness on the abstract side (RefinementFairness.swift); TLC agrees on each.
        try live("RefinedFinish", try RefinedFinish.Machine.makeMachine(), expected: ["refines": "held"])
        try live("RefinedFinishUnfair", try RefinedFinishUnfair.Machine.makeMachine(), expected: ["refines": "violated"])
        try live("RefinedFinishFair", try RefinedFinishFair.Machine.makeMachine(), expected: ["refines": "held"])
        try live("RefinedStrongByWeak", try RefinedStrongByWeak.Machine.makeMachine(), expected: ["refines": "violated"])
        // Refinement checked on the steps the search turns away, and under a view (review of PR 696).
        // Today's checker never checks the step the constraint turns away and says held; TLC says violated.
        try compare("PlantedConstrainedRefinement", [try PlantedConstrainedRefinement.Machine.makeMachine()],
                    checkDeadlock: false, expected: ClaimTable(claims: ["refines": "held"]),
                    composedExpected: ClaimTable(claims: ["refines": "violated"]), describe: { "\($0.state.n)" })
        try viewed("PlantedViewRefinement", CheckRequest<PlantedViewRefinement.Machine>("view", checking: [.refines],
                                                                                       deadlock: nil, view: "nothing"),
                   // Today's checker leaves a refinement under a view undecided.
                   expected: ClaimTable(claims: ["refines": "undecided"]),
                   composedExpected: ClaimTable(claims: ["refines": "violated"]), describe: { "\($0.state.n)" })
        try live("RefinedStrongByStrong", try RefinedStrongByStrong.Machine.makeMachine(), expected: ["refines": "held"])
        try compare("PlantedUnreachedGoal", [try PlantedUnreachedGoal.Machine.makeMachine()], checkDeadlock: false,
                    expected: ClaimTable(claims: ["seven": "unreached"], states: 4, edges: 3),
                    describe: { "\($0.state.count)" })
    }
}
