import Foundation
@testable import SwiftTLA
@testable import ParityModels
import SwiftTLAMacros
#if canImport(PortRegistry)
import PortRegistry
import UpstreamParity
#endif

/// A process counts to 3; the action constraint follows only steps that end at 1 or below. (Today's
/// ActionConstrainedCounter.)
@TLAModel
struct ComposedActionConstrained {
    private(set) var count: Int = 0

    @Process
    private static func run() async throws {
        while true {
            try await advance()
        }
    }

    @Step private mutating func advance() throws {
        try #when(count < 3)
        count += 1
    }

    @ActionConstraint func allowed(next: Self) -> Bool { next.count <= 1 }
    @Invariant var belowTwo: Bool { count < 2 }
}

/// Counts up to six and resets; the state constraint keeps only states at four or below.
@TLAModel
struct ComposedStateConstrained {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 6)
        count += 1
    }

    @Action mutating func reset() throws {
        try #when(count > 0)
        count = 0
    }

    @Constraint var small: Bool { count <= 4 }
    @Invariant var belowSix: Bool { count < 6 }
}

/// Starts anywhere from 0 to 2 and steps by two up to 6; 5 breaks its invariant.
@TLAModel
struct ComposedManyStarts {
    private(set) var count = #anyOf([0, 1, 2])

    @Action mutating func up() throws {
        try #when(count < 5)
        count += 2
    }

    @Invariant var notFive: Bool { count != 5 }
}

/// Counts up to five and can reset; three breaks its invariant.
@TLAModel
struct ComposedCountToThree {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 5)
        count += 1
    }

    @Action mutating func reset() throws {
        try #when(count > 0)
        count = 0
    }

    @Invariant var belowThree: Bool { count < 3 }
}

/// Counts up to four and can reset; every claim holds.
@TLAModel
struct ComposedSmallCounter {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 4)
        count += 1
    }

    @Action mutating func reset() throws {
        try #when(count > 0)
        count = 0
    }

    @Invariant var withinFour: Bool { count <= 4 }
}

/// Counts up to two and then can do nothing: a deadlock.
@TLAModel
struct ComposedStuckCounter {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 2)
        count += 1
    }

    @Invariant var withinTwo: Bool { count <= 2 }
}

/// Two counters that each climb to 149 in either order: 22,500 states and 44,700 edges, for a first speed number.
@TLAModel
struct ComposedGrid {
    private(set) var x: Int = 0
    private(set) var y: Int = 0

    @Action mutating func right() throws {
        try #when(x < 149)
        x += 1
    }

    @Action mutating func up() throws {
        try #when(y < 149)
        y += 1
    }

    @Invariant var inside: Bool { x + y <= 298 }
}

struct ComposedRefusal: Error { let action: String }

/// The outer edge of the composed `Checker`: it runs the author's model, keeps the states and the seen table, and
/// answers the Checker's questions. It decides nothing.
struct ComposedRun<Machine: StateMachine> {
    typealias Output = SwiftTLA.Checker.Machine.Output
    var stored: [Machine] = []
    var ids: [AnyHashable: Int] = [:]
    /// The same, by snapshot, when there is no view: a typed key skips AnyHashable's boxing and dynamic compare.
    var snapshotIDs: [Machine.Snapshot: Int] = [:]
    var levels: [Int] = []
    var edges = 0
    var sends = 0
    var confirms = 0
    var verdict: String?
    var trace: [Machine.Snapshot] = []
    var violated: [Machine.Property] = []
    /// What exploring found: each finding's arrival and the invariants it broke, each one's trace to its arrival,
    /// and the trace to each stop reported.
    var findings: Findings?
    var findingArrivals: [Machine.Snapshot] = []
    var findingClaims: [[Machine.Property]] = []
    var findingTraces: [Int: [Machine.Snapshot]] = [:]
    var stopTraces: [Int: [Machine.Snapshot]] = [:]
    /// Every invariant some finding broke.
    var broken: Set<Machine.Property> { Set(findingClaims.joined()) }
    /// The goals some state met, and whether the search went through every state.
    var goals: GoalReport?
    /// Each temporal claim's result, once the graph is judged.
    var temporal: [Machine.Property: TemporalStatus] = [:]
    /// For each broken temporal claim with a behavior inside the graph: the path, then the loop (empty for a broken
    /// `always` outside any conditional).
    var temporalTraces: [Machine.Property: Trace] = [:]
    /// The graph the temporal claims were judged on.
    var temporalGraph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])

    /// `identify` gives a state's identity under the check's view, at a level; without one, a state is its snapshot.
    /// `freeze` names the fields a global freeze watches and the value that freezes them.
    init(_ initial: [Machine], properties: Set<Machine.Property>, budget: Int, checkDeadlock: Bool,
         identify: ((Machine, Int) throws -> AnyHashable)? = nil, freeze: GlobalFreeze? = nil,
         fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]? = nil) throws {
        func identity(_ machine: Machine, atLevel level: Int) throws -> AnyHashable {
            try identify?(machine, level) ?? AnyHashable(machine.snapshot)
        }
        let watched = try (freeze?.fields ?? []).map { field in
            guard let token = TLAStateProjection.Token(validating: field.formalName) else {
                throw ComposedRefusal(action: "freeze field \(field.formalName)")
            }
            return token
        }
        /// For each watched field, whether the move changes it and whether it now holds the freeze's goal.
        func freezeFields(from source: Machine?, to target: Machine) throws -> (changed: FieldSet, containsGoal: FieldSet) {
            guard let freeze, !watched.isEmpty else { return (FieldSet(members: []), FieldSet(members: [])) }
            let after = try target.formalProjection(of: target.snapshot)
            let before = try source.map { try $0.formalProjection(of: $0.snapshot) }
            let changed = watched.map { token in before.map { $0.value(for: token) != after.value(for: token) } ?? false }
            let containsGoal = try watched.map { token in
                guard case .function(let values) = after.value(for: token) else {
                    throw ComposedRefusal(action: "freeze field is not a function")
                }
                return values.values.contains(.int(freeze.goal))
            }
            return (FieldSet(members: changed), FieldSet(members: containsGoal))
        }
        func stops(_ machine: Machine, hasSuccessor: Bool) throws -> Bool {
            try checkDeadlock && machine._isStopped(hasSuccessor: hasSuccessor)
        }
        let conditions = try initial.first?.temporalProperties(checking: properties) ?? [:]
        // Refinement claims are judged with the temporal claims, from the facts the model's mapping gives.
        let refinementClaims = Set(Machine.refinementProperties).intersection(properties)
        let temporalOrder = Machine.Property.allCases.filter { conditions[$0] != nil || refinementClaims.contains($0) }
        var refinements: [Machine.Property: Result<RefinementFacts<Machine>.Claim, any Error>] = [:]
        let temporalClaims = temporalOrder.count
        let promises = try fairness ?? initial.first?.fairnessConditions() ?? []
        // Moves in graph order, by the action that made them.
        var moveActions: [Machine.Action] = []
        // Claims whose `always` part an arrival outside the graph broke.
        var brokenOutside: Set<Machine.Property> = []
        // Refinement claims whose mapping failed on an arrival outside the graph.
        var refinementsUnknown: Set<Machine.Property> = []
        func holds(_ predicate: @Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool) throws -> StateSet {
            StateSet(members: try stored.map { try predicate($0.snapshot, $0.snapshot) })
        }
        /// The claim's parts over `graph`, the whole claim first, each part before its own parts.
        func parts(of condition: TemporalCondition<@Sendable (Machine.Snapshot, Machine.Snapshot) throws -> Bool>,
                   over graph: StateGraph, into list: inout [TemporalPart]) throws -> Int {
            let index = list.count
            let none = StateSet(members: stored.map { _ in false })
            let all = StateSet(members: stored.map { _ in true })
            list.append(TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: []))
            let part: TemporalPart
            switch condition {
            case .always(let predicate):
                let steps = try (1..<graph.count + 1).flatMap { source in
                    try (graph.offsets[source - 1]..<graph.offsets[source]).map { edge in
                        try predicate(stored[source - 1].snapshot, stored[graph.targets[edge] - 1].snapshot)
                    }
                }
                part = TemporalPart(kind: .always, holds: try holds(predicate), trigger: none, steps: steps, parts: [])
            case .eventually(let goal):
                part = TemporalPart(kind: .eventually, holds: try holds(goal), trigger: none, steps: [], parts: [])
            case .alwaysEventually(let goal):
                part = TemporalPart(kind: .alwaysEventually, holds: try holds(goal), trigger: none, steps: [], parts: [])
            case .eventuallyAlways(let goal):
                part = TemporalPart(kind: .eventuallyAlways, holds: try holds(goal), trigger: none, steps: [], parts: [])
            case .leadsTo(let trigger, let goal):
                part = TemporalPart(kind: .leadsTo, holds: try holds(goal), trigger: try holds(trigger), steps: [], parts: [])
            case .eventuallyIfEver(let trigger, let goal):
                part = TemporalPart(kind: .eventuallyIfEver, holds: try holds(goal), trigger: try holds(trigger),
                                    steps: [], parts: [])
            case .all(let conditions):
                let inner = try conditions.map { try parts(of: $0, over: graph, into: &list) }
                part = TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: inner)
            case .conditional(let predicate, let yes, let no):
                let inner = [try parts(of: yes, over: graph, into: &list), try parts(of: no, over: graph, into: &list)]
                part = TemporalPart(kind: .conditional, holds: try holds(predicate), trigger: none, steps: [], parts: inner)
            }
            list[index] = part
            return index
        }
        var explored = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
        // Today's checker looks for a shorter stop only in linked models with deadlock checked and no freeze.
        let shorterStops = checkDeadlock && freeze == nil && Machine.self is any LinkedProvider.Type
        var checker = try SwiftTLA.Checker.Machine.makeMachine(configuration: .init(budget: budget,
            goals: Machine.reachabilityProperties.count, invariants: Machine.invariantProperties.count,
            usesView: identify != nil, frozenFields: watched.count,
            shorterStops: shorterStops, temporalClaims: temporalClaims))
        // An arrival and the action that made it (none for an initial state).
        var arrivalActions: [Machine.Action?] = []
        var currentAction: Machine.Action?
        var pending: [Output] = []
        var arrivals: [Machine] = []
        var current: Machine?
        var level = 1
        var expanding = 0
        var lastViolation: [Machine.Property] = []
        let invariantOrder = Machine.invariantProperties
        var lastArrival: Machine.Snapshot?
        // DIRECT=1 drives the author's struct in place (`_LinkedModel`), as an actor of the one runtime would: apply
        // the input, then take turns until none runs. Otherwise every send goes through the generated machine.
        let direct = ProcessInfo.processInfo.environment["DIRECT"] != nil
        var model = SwiftTLA.Checker(budget: budget, goals: Machine.reachabilityProperties.count,
                                     invariants: invariantOrder.count, usesView: identify != nil,
                                     frozenFields: watched.count, shorterStops: shorterStops,
                                     temporalClaims: temporalClaims)
        // The turns that can run, listed into one buffer that every poll reuses.
        var turns: [SwiftTLA.Checker._Turn] = []
        func send(_ action: SwiftTLA.Checker.Machine.Action) throws {
            sends += 1
            guard direct else { return pending += try checker.send(action) }
            try DirectDrive.send(action, to: &model, turns: &turns, said: &pending)
        }
        func nextArrival() throws {
            if arrivals.isEmpty {
                current = nil
                if expanding == 0 {
                    try send(.initialsDone)
                } else {
                    // Which answer counts depends on whether a move survived the freeze, which the Checker decides.
                    let source = stored[expanding - 1]
                    let withMoves = try stops(source, hasSuccessor: true)
                    let without = try stops(source, hasSuccessor: false)
                    try send(.expanded(stoppedWithMoves: withMoves, stoppedWithout: without))
                }
            } else {
                current = arrivals.removeFirst()
                currentAction = arrivalActions.removeFirst()
                var permitted = true
                let source = expanding > 0 ? stored[expanding - 1] : nil
                if let source {
                    var context = CheckingContext(registers: try source.initialCheckingRegisters())
                    permitted = try source.satisfiesActionConstraint(to: current!, checking: &context)
                }
                let fields = try freezeFields(from: source, to: current!)
                try send(.arrive(changed: fields.changed, containsGoal: fields.containsGoal, permitted: permitted))
            }
        }
        var searchingLoops = false
        try send(.start)
        while !pending.isEmpty || (verdict == nil && searchingLoops) {
            // [dent] The temporal check's loop search takes turns only when sent.
            if pending.isEmpty {
                try send(.searchLoops)
                continue
            }
            let output = pending.removeFirst()
            if case .verdict(_, let report) = output { goals = report }
            switch output {
            case .initialStates:
                arrivals = initial
                arrivalActions = initial.map { _ in nil }
                try nextArrival()
            case .expand(let id):
                let state = id.number
                expanding = state
                level = levels[state - 1] + 1
                let successors = try stored[state - 1].successors()
                arrivals = successors.map { $0.machine }
                arrivalActions = successors.map { $0.action }
                try nextArrival()
            case .checkConstraint: try send(.constraint(holds: try current!.satisfiesStateConstraint()))
            case .lookUpIdentity:
                // A view can make the arrival the same state as one stored with a different snapshot: it moved.
                let seen = identify == nil ? snapshotIDs[current!.snapshot] ?? 0
                    : ids[try identity(current!, atLevel: level)] ?? 0
                try send(.identity(seen: seen, moved: seen > 0 && stored[seen - 1].snapshot != current!.snapshot))
            case .probeTemporal, .temporal:
                // An arrival the graph will not keep: its `always` parts are checked here, at the state and on the move.
                let source = expanding > 0 ? stored[expanding - 1] : nil
                if !refinementClaims.isEmpty {
                    // A refinement claim is broken by the arrival when it starts or steps outside the abstract model.
                    let facts = RefinementFacts<Machine>(
                        states: (source.map { [$0.snapshot] } ?? []) + [current!.snapshot],
                        initial: source == nil ? [0] : [], moves: source == nil ? [] : [(source: 0, target: 1)])
                    try current!._visitRefinements(checking: refinementClaims, facts)
                    for (property, result) in facts.claims {
                        switch result {
                        case .success(let claim):
                            if claim.starts.contains(false) || claim.steps.contains(false) {
                                brokenOutside.insert(property)
                            }
                        case .failure: refinementsUnknown.insert(property)
                        }
                    }
                }
                for property in temporalOrder where !brokenOutside.contains(property) && conditions[property] != nil {
                    let broken = try conditions[property]!.safetyPredicates.contains { predicate in
                        try !predicate(current!.snapshot, current!.snapshot)
                            || (source != nil && !predicate(source!.snapshot, current!.snapshot))
                    }
                    if broken { brokenOutside.insert(property) }
                }
                try send(.probed)
            case .fairness(let graph):
                explored = graph
                temporalGraph = graph
                searchingLoops = true
                let count = promises.count
                var takes = Array(repeating: false, count: graph.targets.count * count)
                var enabled = Array(repeating: false, count: graph.count * count)
                for source in 1..<graph.count + 1 {
                    let from = stored[source - 1]
                    for edge in graph.offsets[source - 1]..<graph.offsets[source] {
                        let to = stored[graph.targets[edge] - 1]
                        for promise in 0..<count where promises[promise].matches(moveActions[edge]) {
                            takes[edge * count + promise] = try promises[promise].changes?(from.snapshot, to.snapshot)
                                ?? (from.snapshot != to.snapshot)
                        }
                    }
                    for (action, to) in try from.successors() {
                        for promise in 0..<count where promises[promise].matches(action) {
                            if try promises[promise].changes?(from.snapshot, to.snapshot) ?? (from.snapshot != to.snapshot) {
                                enabled[(source - 1) * count + promise] = true
                            }
                        }
                    }
                }
                if !refinementClaims.isEmpty {
                    let facts = RefinementFacts<Machine>(
                        states: stored.map(\.snapshot), initial: graph.initial.map { $0 - 1 },
                        moves: (1..<graph.count + 1).flatMap { source in
                            (graph.offsets[source - 1]..<graph.offsets[source]).map { edge in
                                (source: source - 1, target: graph.targets[edge] - 1)
                            }
                        })
                    try stored[0]._visitRefinements(checking: refinementClaims, facts)
                    refinements = facts.claims
                }
                try send(.promised(fairness: Fairness(strong: promises.map(\.isStrong), takes: takes, enabled: enabled)))
            case .temporalClaim(let number):
                let property = temporalOrder[number.number - 1]
                let none = StateSet(members: stored.map { _ in false })
                let all = StateSet(members: stored.map { _ in true })
                switch refinements[property] {
                case .success(let facts):
                    // Every behavior maps to one of the abstract model: an `always` part for its starts and steps, and
                    // a fairness part for each of its promises.
                    let promises = facts.promises.map { promise in
                        TemporalPart(kind: promise.strong ? .strongFairness : .weakFairness,
                                     holds: StateSet(members: promise.enabled.map { !$0 }), trigger: none,
                                     steps: promise.takes, parts: [])
                    }
                    let steps = TemporalPart(kind: .always, holds: StateSet(members: facts.starts), trigger: none,
                                             steps: facts.steps, parts: [])
                    try send(.answered(claim: TemporalClaim(
                        parts: [TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [],
                                             parts: Array(1..<promises.count + 2)), steps] + promises,
                        settled: brokenOutside.contains(property) ? .violated
                            : refinementsUnknown.contains(property) ? .unavailable : .none)))
                case .failure:
                    try send(.answered(claim: TemporalClaim(
                        parts: [TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: [])],
                        settled: .unavailable)))
                case nil:
                    guard let condition = conditions[property] else {
                        // A refinement claim its visitor gave no facts for: not decided.
                        try send(.answered(claim: TemporalClaim(
                            parts: [TemporalPart(kind: .conjunction, holds: all, trigger: none, steps: [], parts: [])],
                            settled: .unavailable)))
                        break
                    }
                    var list: [TemporalPart] = []
                    _ = try parts(of: condition, over: explored, into: &list)
                    try send(.answered(claim: TemporalClaim(parts: list,
                                                            settled: brokenOutside.contains(property) ? .violated : .none)))
                }
            case .temporalVerdict(let claim, let status, let trace):
                temporal[temporalOrder[claim.number - 1]] = status
                if status == .violated && !trace.path.isEmpty {
                    temporalTraces[temporalOrder[claim.number - 1]] = trace
                }
            case .reachability:
                let met = try current!.matchedReachabilityProperties(checking: properties)
                try send(.observedGoals(found: GoalSet(members: Machine.reachabilityProperties.map(met.contains))))
            case .invariants:
                lastViolation = try current!.violatedInvariants(checking: properties, atLevel: level)
                lastArrival = current!.snapshot
                try send(.safety(broken: InvariantSet(members: invariantOrder.map(lastViolation.contains))))
            case .found:
                // Said after the arrival's fate, so the arrival is the one whose invariants were asked last.
                findingArrivals.append(lastArrival!)
                findingClaims.append(lastViolation)
            case .findings(let found):
                findings = found
                // A finding at an initial arrival has no path: its trace is the arrival alone.
                for number in 1..<found.sources.count + 1 where found.sources[number - 1] == 0 {
                    findingTraces[number] = [findingArrivals[number - 1]]
                }
            case .finding(let number, let path):
                findingTraces[number] = path.path.map { stored[$0 - 1].snapshot } + [findingArrivals[number - 1]]
            case .stopped(let at, let path):
                stopTraces[at.number] = path.path.map { stored[$0 - 1].snapshot }
            case .admitted(let id):
                let state = id.number
                stored.append(current!)
                if identify == nil {
                    snapshotIDs[current!.snapshot] = state
                } else {
                    ids[try identity(current!, atLevel: level)] = state
                }
                levels.append(level)
                if expanding > 0 {
                    edges += 1
                    moveActions.append(currentAction!)
                }
                try nextArrival()
            case .retained:
                if expanding > 0 {
                    edges += 1
                    moveActions.append(currentAction!)
                }
                try nextArrival()
            case .skipped: try nextArrival()
            case .confirm(let from, let to):
                confirms += 1
                let target = stored[to.number - 1].snapshot
                try send(.stepped(taken: try stored[from.number - 1].successors().contains {
                    $0.machine.snapshot == target
                }))
            case .verdict(.broken, _) where findings!.lead == 0 && findings!.leadStop == 0:
                // Nothing the search found: a temporal claim broke, and carries its own behavior.
                verdict = "temporal broken"
            case .verdict(.broken, _) where findings!.lead == 0:
                verdict = "deadlock"
                trace = stopTraces[findings!.leadStop]!
            case .verdict(.broken, _):
                verdict = "broken"
                trace = findingTraces[findings!.lead]!
                violated = findingClaims[findings!.lead - 1]
            case .verdict(.holds, _): verdict = "holds"
            case .verdict(.undecided, _): verdict = "undecided"
            case .noInitialStates: verdict = "no initial states"
            case .checkerBug: verdict = "checker bug"
            }
        }
    }
}

/// What a check found, in words both checkers can fill in. Counts are compared only when the search finished.
struct Finding: Equatable {
    var kind: String
    var states = 0
    var edges = 0
    var violated: [String] = []
    var trace: [String] = []
    var seconds = 0.0

    static func == (a: Self, b: Self) -> Bool {
        a.kind == b.kind && a.violated == b.violated && a.trace == b.trace
            && (a.kind != "holds" || (a.states == b.states && a.edges == b.edges))
    }

    var sends = 0

    var line: String {
        kind + (kind == "holds" ? ", \(states) states, \(edges) edges" : "")
            + (violated.isEmpty ? "" : " \(violated)") + (trace.isEmpty ? "" : ", trace of \(trace.count)")
    }
}

func todaysCheck<Machine: StateMachine>(_ machines: [Machine], checking: ModelChecks<Machine.Property>,
                                                budget: Int) throws -> Finding {
    let start = Date()
    let report = try CheckReport(initial: machines, checking: checking, maximumStates: budget, behavior: .specification,
        fairness: nil, search: (identity: .fullSnapshot, viewOperator: nil,
                                run: ReachabilityGraph.search(machines, maximumStates: budget)))
    var found: Finding
    switch report.outcome {
    case .exhausted(let graph): found = Finding(kind: "holds", states: graph.stateCount, edges: graph.edgeCount)
    case .counterexample(let example):
        let deadlock = example.violations.contains(.deadlock)
        found = Finding(kind: deadlock ? "deadlock" : "broken")
        found.violated = example.violations.compactMap {
            if case .invariant(let property) = $0 { return "\(property)" } else { return nil }
        }.sorted()
        found.trace = example.trace.map { "\($0.state)" }
    case .incomplete: found = Finding(kind: "undecided")
    }
    found.seconds = Date().timeIntervalSince(start)
    return found
}

private func composedCheck<Machine: StateMachine>(_ machines: [Machine], checking: ModelChecks<Machine.Property>,
                                                  budget: Int) throws -> Finding {
    let start = Date()
    let run = try ComposedRun(machines, properties: checking.properties, budget: budget,
                              checkDeadlock: checking.checkDeadlock, freeze: checking.globalFreeze)
    var found = Finding(kind: "no verdict", states: run.stored.count, edges: run.edges)
    if let verdict = run.verdict { found.kind = verdict }
    found.sends = run.sends
    found.violated = run.violated.map { "\($0)" }.sorted()
    found.trace = run.trace.map { "\($0)" }
    found.seconds = Date().timeIntervalSince(start)
    return found
}

/// Every model with only safety claims, checked by both; prints the differences and how many match.
enum ComposedFirstRun {
    static let budget = Int(ProcessInfo.processInfo.environment["BUDGET"] ?? "") ?? 50_000

    /// With `strict`, each model goes through the strict claim-by-claim comparison instead.
    static func run(strict tally: inout StrictTally?) throws {
        var strict = tally
        defer { tally = strict }
        var matched = 0, differ = 0, skipped: [String] = []
        var todayTime = 0.0, composedTime = 0.0
        func compare<Machine: StateMachine>(_ name: String, _ machines: [Machine],
                                            _ checking: ModelChecks<Machine.Property>,
                                            identify: ((Machine, Int) throws -> AnyHashable)? = nil,
                                            report: (() throws -> CheckReport<Machine>)? = nil,
                                            fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]? = nil) throws {
            if strict != nil {
                return try strict!.compare(name, machines, checking: checking, budget: budget, identify: identify,
                                           report: report, fairness: fairness)
            }
            let today = try todaysCheck(machines, checking: checking, budget: budget)
            let composed = try composedCheck(machines, checking: checking, budget: budget)
            if ProcessInfo.processInfo.environment["SENDS"] != nil {
                print("\(name): \(composed.sends) sends for \(composed.states) states")
            }
            todayTime += today.seconds
            composedTime += composed.seconds
            if today == composed {
                matched += 1
            } else {
                differ += 1
                print("DIFFERS \(name)\n  today:    \(today.line)\n  composed: \(composed.line)")
            }
        }
        func own<Machine: StateMachine>(_ machines: [Machine]) throws {
            try compare(Machine._modelDeclarationName, machines,
                        .init(properties: Set(Machine.Property.allCases), checkDeadlock: true))
        }
        try own([try ComposedCountToThree.Machine.makeMachine()])
        try own([try ComposedSmallCounter.Machine.makeMachine()])
        try own([try ComposedStuckCounter.Machine.makeMachine()])
        try own(try ComposedActionConstrained.Machine.initialMachines())
        try own(try ComposedStateConstrained.Machine.initialMachines())
        try own(try ComposedManyStarts.Machine.initialMachines())
        func scenario<Scenario: ModelValidationScenario>(_ scenario: Scenario, port: String) throws {
            let name = "\(port)/\(scenario.name)"
            let machines = try scenario.initialMachines()
            guard let first = machines.first else { return skipped.append("\(name) (no starts)") }
            var reasons: [String] = []
            // A decisive check searches every state as an exhaustive one does; only random runs are left out.
            if case .simulation = scenario.checkingMode { reasons.append("random runs") }
            // The strict comparison takes views, fairness and temporal claims too: today's report decides them.
            if scenario.usesView && strict == nil { reasons.append("view") }
            if scenario.selectedFairnessProfileName != nil && strict == nil { reasons.append("fairness") }
            if scenario.usesSampledInitialStates { reasons.append("sampled starts") }
            if strict == nil, !(try first.temporalProperties(checking: scenario.checking.properties)).isEmpty {
                reasons.append("temporal")
            }
            guard reasons.isEmpty else { return skipped.append("\(name) (\(reasons.joined(separator: ", ")))") }
            let identify: ((Scenario.Machine, Int) throws -> AnyHashable)? = scenario.usesView ? { machine, level in
                AnyHashable(try scenario.formalIdentityProjection(of: machine.snapshot, using: machine, atLevel: level))
            } : nil
            try compare(name, machines, scenario.checking, identify: identify,
                        report: { try scenario.checkReport(initial: machines, maximumStates: budget) },
                        // Initial and next alone promises no fairness: a behavior may stop anywhere.
                        fairness: scenario.behavior == .specification ? try scenario.fairnessConditions(on: first) : [])
        }
        let only = ProcessInfo.processInfo.environment["ONLY"]
        // The validation models the parity corpus registers (ModelValidationCorpus.swift), in its order.
        let corpus: [(String, () throws -> Void)] = [
            ("OrderedCallChecks", { for each in [OrderedCallChecks.complete] { try scenario(each, port: "OrderedCallChecks") } }),
            ("ConfiguredCounter", { for one in try ConfiguredCounter.scenarios() { try scenario(one, port: "ConfiguredCounter") } }),
            ("ConfiguredProcessMachine", { for one in try ConfiguredProcessMachine.scenarios() { try scenario(one, port: "ConfiguredProcessMachine") } }),
            ("WeaklyFairConfiguredProcessMachine", { for one in try WeaklyFairConfiguredProcessMachine.scenarios() { try scenario(one, port: "WeaklyFairConfiguredProcessMachine") } }),
            ("StronglyFairConfiguredProcessMachine", { for one in try StronglyFairConfiguredProcessMachine.scenarios() { try scenario(one, port: "StronglyFairConfiguredProcessMachine") } }),
            ("ConstantStateClaims", { for one in try ConstantStateClaims.scenarios() { try scenario(one, port: "ConstantStateClaims") } }),
            ("LabelledPropertyClaims", { for one in try LabelledPropertyClaims.scenarios() { try scenario(one, port: "LabelledPropertyClaims") } }),
            ("ParameterizedAtomicSteps", { for one in try ParameterizedAtomicSteps.scenarios() { try scenario(one, port: "ParameterizedAtomicSteps") } }),
            ("ScopedReachabilityClaims", { for one in try ScopedReachabilityClaims.scenarios() { try scenario(one, port: "ScopedReachabilityClaims") } }),
            ("IndependentAtomicSteps", { for one in try IndependentAtomicSteps.scenarios() { try scenario(one, port: "IndependentAtomicSteps") } }),
            ("ConfiguredDictionaryValues", { for one in try ConfiguredDictionaryValues.scenarios() { try scenario(one, port: "ConfiguredDictionaryValues") } }),
            ("NonEmptySubsetSelectionModel", { for one in try NonEmptySubsetSelectionModel.scenarios() { try scenario(one, port: "NonEmptySubsetSelectionModel") } }),
            ("RecordUnionOrderingModel", { for one in try RecordUnionOrderingModel.scenarios() { try scenario(one, port: "RecordUnionOrderingModel") } }),
            ("RecordUnionFieldDomainModel", { for one in try RecordUnionFieldDomainModel.scenarios() { try scenario(one, port: "RecordUnionFieldDomainModel") } }),
            ("RecordUnionSentinelModel", { for one in try RecordUnionSentinelModel.scenarios() { try scenario(one, port: "RecordUnionSentinelModel") } }),
            ("ScopedTemporalClaims", { for one in try ScopedTemporalClaims.scenarios() { try scenario(one, port: "ScopedTemporalClaims") } }),
            ("MixedStepComposition", { for one in try MixedStepComposition.scenarios() { try scenario(one, port: "MixedStepComposition") } }),
            ("RecursiveStep", { for one in try RecursiveStep.scenarios() { try scenario(one, port: "RecursiveStep") } }),
            ("RefinementScenarioCounter", { for one in try RefinementScenarioCounter.scenarios() { try scenario(one, port: "RefinementScenarioCounter") } }),
            ("ParameterizedRefinementCounter", { for one in try ParameterizedRefinementCounter.scenarios() { try scenario(one, port: "ParameterizedRefinementCounter") } }),
            ("RecurringPopulation", { for one in try RecurringPopulation.scenarios() { try scenario(one, port: "RecurringPopulation") } }),
            ("ConditionalTemporalClaims", { for one in try ConditionalTemporalClaims.scenarios() { try scenario(one, port: "ConditionalTemporalClaims") } }),
            ("TransitionPropertyClaims", { for one in try TransitionPropertyClaims.scenarios() { try scenario(one, port: "TransitionPropertyClaims") } }),
            ("SelectedChecksModel", { for one in try SelectedChecksModel.scenarios() { try scenario(one, port: "SelectedChecksModel") } }),
            ("UnselectedPredicateModel", { for one in try UnselectedPredicateModel.scenarios() { try scenario(one, port: "UnselectedPredicateModel") } })
        ]
        for (name, run) in corpus where only == nil || name == only {
            do {
                try run()
            } catch {
                differ += 1
                print("FAILED \(name): \(error)")
            }
        }
        if only == nil || only == "ReportCommandHistory" {
            try scenario(CheckRequest<ReportCommandHistory.Machine>("byPhase", checking: [.historyBelowTwo], deadlock: nil,
                                                                    view: "phaseKey"), port: "ReportCommandHistory")
        }
        if only == nil || only == "ComposedGrid" { try own([try ComposedGrid.Machine.makeMachine()]) }
        // PORTS=all (or PORTS=id,id) adds the upstream ports (built with SWIFTTLA_UPSTREAM_EXAMPLES=1).
        #if canImport(PortRegistry)
        if let ports = ProcessInfo.processInfo.environment["PORTS"] {
            let picked = Set(ports.split(separator: ",").map(String.init))
            let after = ProcessInfo.processInfo.environment["AFTER"]
            var started = after == nil
            for port in publishedPorts().models where picked.contains(port.id) || picked.contains("all") {
                // AFTER=id resumes a run after that port.
                if !started { started = port.id == after; continue }
                print("port \(port.id)")
                do {
                    for each in try port.scenarios() { try scenario(each, port: port.id) }
                } catch {
                    differ += 1
                    print("FAILED \(port.id): \(error)")
                }
            }
        }
        #endif
        print("\(matched) match, \(differ) differ, \(skipped.count) skipped (liveness, fairness, views and the like)")
        print(String(format: "time: today %.2f s, composed %.2f s", todayTime, composedTime))
        if ProcessInfo.processInfo.environment["SKIPPED"] != nil { print(skipped.joined(separator: "\n")) }
    }
}

/// The engine's own models checked by today's checker, each alone: their claims must hold, and nothing may trap.
/// SELF=1 runs this instead of the side-by-side run.
enum SelfCheck {
    static func run() throws {
        for usesView in [false, true] {
            for stopOnViolation in [false, true] {
                for stopOnReachability in [false, true] {
                    typealias Machine = SwiftTLA.ArrivalReview.Machine
                    let machine = try Machine.makeMachine(configuration: .init(usesView: usesView,
                        stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability))
                    let found = try todaysCheck([machine], checking: .init(properties: Set(Machine.Property.allCases),
                        checkDeadlock: false), budget: 1_000_000)
                    print("ArrivalReview view \(usesView) stopOnViolation \(stopOnViolation) "
                        + "stopOnReachability \(stopOnReachability): \(found.line)")
                }
            }
        }
        for budget in [1, 2] {
            for temporalClaims in [false, true] {
                // Without a freeze or shorter stops, and with both.
                for frozenFields in [0, 1] {
                    typealias Machine = SwiftTLA.Checker.Machine
                    let machines = try Machine.initialMachines(configuration: .init(budget: budget, goals: 1,
                        invariants: 1, usesView: false, frozenFields: frozenFields, shorterStops: frozenFields == 1,
                        temporalClaims: temporalClaims ? 1 : 0))
                    let found = try todaysCheck(machines, checking: .init(properties: Set(Machine.Property.allCases),
                        checkDeadlock: false), budget: 2_000_000)
                    print("Checker budget \(budget) temporalClaims \(temporalClaims) frozenFields \(frozenFields) "
                        + "shorterStops \(frozenFields == 1): \(found.line)")
                }
            }
        }
    }
}

/// Drives the Checker's struct in place, as an actor of the one runtime would: apply the input, then take turns until
/// none runs. The struct is passed `inout`, so listing its turns reads it where it is instead of copying it out of the
/// closure's box.
enum DirectDrive {
    static func send(_ action: SwiftTLA.Checker.Machine.Action, to model: inout SwiftTLA.Checker,
                     turns: inout [SwiftTLA.Checker._Turn], said: inout [SwiftTLA.Checker.Machine.Output]) throws {
        guard model._applyBeyondCheckedSizes(action) else { throw ComposedRefusal(action: "\(action)") }
        said += model._said
        model._said.removeAll(keepingCapacity: true)
        var taken = 0
        while takeTurn(&model, turns: &turns) {
            said += model._said
            model._said.removeAll(keepingCapacity: true)
            taken += 1
            if taken > 1_000_000_000 { fatalError("after \(action), turns never stop: \(turns)") }
        }
    }

    /// Takes the first turn that runs; false when none does.
    private static func takeTurn(_ model: inout SwiftTLA.Checker, turns: inout [SwiftTLA.Checker._Turn]) -> Bool {
        turns.removeAll(keepingCapacity: true)
        model._turns { turns.append($0) }
        for turn in turns where model._take(turn) { return true }
        return false
    }
}
