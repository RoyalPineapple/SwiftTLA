import SwiftTLA
import SwiftTLAMacros

/// Does each temporal claim hold on the explored graph?
///
/// Out loud: ask once for the fairness promises, and find where any fair behavior can end up: the fair groups of the
/// whole graph, where every state also stutters. Then, claim by claim, ask for the claim's parts. For each liveness
/// part, find the fair groups a behavior that breaks it would have to loop in. Then judge the parts from the last to
/// the whole claim, the way its rules below say:
///
/// - An `always` part outside any conditional is broken when a state the claim starts from reaches a state or a move
///   that breaks its condition. Inside a conditional it is broken only if a fair behavior can go on after that move.
/// - A liveness part is broken when a behavior can get from where the claim starts to one of its loops the way the
///   part's shape allows: staying where the goal is false, or passing a trigger first.
/// - A conjunction or a conditional combines its parts' results; a conditional's branches start only from the starts
///   where its condition holds (then) or not (else).
///
/// A part with no fair behavior to judge says nothing (vacuous).
///
/// A broken claim comes with a behavior that breaks it, found in the part that decided it: the shortest path from a
/// start to the bad state or move, and for a liveness part, or an `always` inside a conditional, on to a state of a
/// fair group, then a loop in that group back to it. The loop passes a state where the goal is false when the part
/// needs one, and for each promise, a move that keeps it or (for a weak one) a state where its action can't run.
/// The path ends where the loop starts and ends; a loop of that one state alone is the behavior stopping there.
@TLAModel
struct TemporalCheck {
    @Outputs enum Output: Hashable, Sendable {
        /// Questions for the outer edge.
        case fairness(graph: StateGraph)
        case claim(number: ClaimID)
        /// The answers: one per claim, in order, then done.
        case verdict(claim: ClaimID, status: TemporalStatus, trace: Trace)
        /// The search for a behavior disagreed with the judge that found the claim broken: a checker bug.
        case contradiction
        case done
    }

    enum Phase: String, CaseIterable, Sendable {
        case idle, promises, behaviors, claim, looping, tracing, reporting
    }

    /// Where the search for the behavior that breaks a claim is: the way into the loop from where it sets out, the
    /// way from a start to there, then the loop, one stop at a time.
    enum Leg: String, CaseIterable, Sendable {
        case toLoop, fromStart, around
    }

    /// The graph is the check's view of the states, not the states themselves: a view or symmetry can hide a move
    /// or a state that breaks a claim. A passing result on this graph is inconclusive.
    let projected: Bool

    @Owned private(set) var loops = FairLoopSearch()
    @Owned private(set) var paths = PathSearch()

    private(set) var phase: Phase = .idle
    private(set) var graph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    private(set) var promises = Fairness(strong: [], takes: [], enabled: [])
    private(set) var claims = 0
    private(set) var number = 0
    private(set) var current = TemporalClaim(parts: [], settled: .none)
    /// The states of the fair groups of the whole graph: where a fair behavior can end up.
    private(set) var fairHomes: Set<Int> = []
    /// For each part judged so far, the states of the fair groups a behavior that breaks it could loop in; empty for
    /// a part that is not a liveness part.
    private(set) var homes: [Set<Int>] = []
    /// The fair groups behind `fairHomes`, and behind each part's `homes`.
    private(set) var fairGroups: [StateSet] = []
    private(set) var homeGroups: [[StateSet]] = []

    /// The behavior that breaks the claim, while it is found: `leg`, the path so far, the loop so far, the group
    /// the loop stays in, the states the loop still has to reach (its own first state last), and for each of them
    /// the one-based graph edge to take after it, zero for none.
    private(set) var leg = Leg.toLoop
    private(set) var path: [Int] = []
    private(set) var loop: [Int] = []
    /// The one-based graph edges of the path, followed by those of the loop, in run order.
    private(set) var edges: [Int] = []
    private(set) var group: Set<Int> = []
    private(set) var stops: [Int] = []
    private(set) var moves: [Int] = []
    /// The moves the loop being searched or written may take.
    private(set) var loopKeep: [Bool] = []

    /// Only the holder asks, after exploring went through every state.
    @Action mutating func check(@In([StateGraph(count: 1, offsets: [0, 0], targets: [], initial: [1]),
                                     StateGraph(count: 2, offsets: [0, 1, 2], targets: [2, 1], initial: [1])]) graph: StateGraph,
                                @In(0...2) claims: Int) {
        self.graph = graph
        self.claims = claims
        number = 0
        fairHomes = []
        fairGroups = []
        homes = []
        homeGroups = []
        phase = .promises
        outputs.fairness(graph: graph)
    }

    /// The fairness promises over the graph, as `Fairness` lays them out.
    @Action mutating func promised(@In([Fairness(strong: [], takes: [], enabled: []),
                                        Fairness(strong: [false], takes: [true, false], enabled: [true, true])]) fairness: Fairness) throws {
        try #when(phase == .promises && fairness.takes.count == graph.targets.count * fairness.strong.count
            && fairness.enabled.count == graph.count * fairness.strong.count)
        promises = fairness
        phase = .behaviors
        loopKeep = everyMove()
        loops.search(graph: stuttering(keeping: loopKeep), fairness: stutteringPromises(keeping: loopKeep),
                     within: everywhere(), meeting: everywhere())
    }

    /// The parts of the claim asked about.
    @Action mutating func answered(@In([
        TemporalClaim(parts: [TemporalPart(kind: .eventually, holds: StateSet(members: [false, true]),
                                           trigger: StateSet(members: [false, false]), steps: [], parts: [])],
                      settled: .none),
        TemporalClaim(parts: [TemporalPart(kind: .always, holds: StateSet(members: [true, true]),
                                           trigger: StateSet(members: [false, false]), steps: [true, false], parts: [])],
                      settled: .none),
        TemporalClaim(parts: [TemporalPart(kind: .conjunction, holds: StateSet(members: [true, true]),
                                           trigger: StateSet(members: [false, false]), steps: [], parts: [1]),
                              TemporalPart(kind: .leadsTo, holds: StateSet(members: [false, true]),
                                           trigger: StateSet(members: [true, false]), steps: [], parts: [])],
                      settled: .none),
        TemporalClaim(parts: [TemporalPart(kind: .eventually, holds: StateSet(members: [false]),
                                           trigger: StateSet(members: [false]), steps: [], parts: [])],
                      settled: .violated)
    ]) claim: TemporalClaim) throws {
        try #when(phase == .claim && Self.fits(claim, graph: graph))
        current = claim
        homes = []
        homeGroups = []
        phase = .looping
        searchNextPart()
    }

    /// One turn of the loop search under way. [dent] A process cannot reach a member yet, so the holder sends this.
    @Fair @Action mutating func search() throws {
        try #when((phase == .behaviors || phase == .looping) && loops.searching)
        try loops.judgeNext()
    }

    @Outputs(of: \Self.loops)
    private mutating func looped(_ output: FairLoopSearch.Output) {
        switch output {
        case .found(let groups):
            let found = Set((1..<graph.count + 1).filter { state in groups.contains { group in group.members[state - 1] } })
            if phase == .behaviors {
                fairHomes = found
                fairGroups = groups
                nextClaim()
            } else {
                homes.append(found)
                homeGroups.append(groups)
                searchNextPart()
            }
        }
    }

    init(projected: Bool) {
        self.projected = projected
    }

    /// What a status says once the graph's view is taken into account: under a view a claim is decided only when a path
    /// breaks it (`needsLoop`).
    func reportable(_ status: TemporalStatus) -> TemporalStatus {
        projected && (status == TemporalStatus.satisfied || status == TemporalStatus.vacuous)
            ? TemporalStatus.unavailable : status
    }

    private mutating func nextClaim() {
        if number == claims {
            phase = .idle
            outputs.done()
        } else {
            number += 1
            phase = .claim
            outputs.claim(number: ClaimID(number: number))
        }
    }

    /// Looks for the next liveness part's loops, or, when every part has its loops, judges the claim.
    private mutating func searchNextPart() {
        let later = (homes.count..<current.parts.count).filter { part in isLiveness(part) }
        if later.isEmpty {
            homes.append(contentsOf: Array(repeating: Set<Int>(), count: current.parts.count - homes.count))
            homeGroups.append(contentsOf: Array(repeating: [StateSet](), count: current.parts.count - homeGroups.count))
            if current.settled != .none || status(of: 0, rounds: current.parts.count) != .violated {
                outputs.verdict(claim: ClaimID(number: number),
                                status: reportable(current.settled != .none ? current.settled
                                                       : status(of: 0, rounds: current.parts.count)),
                                trace: Trace(path: [], loop: [], edges: []))
                nextClaim()
            } else if projected && needsLoop(culprit(0, rounds: current.parts.count)) {
                // Under a view an edge's action is the first arrival's, so a loop judged fair may not be: only a
                // path, which Replay confirms move by move, is evidence.
                outputs.verdict(claim: ClaimID(number: number), status: .unavailable, trace: Trace(path: [], loop: [], edges: []))
                nextClaim()
            } else {
                trace(culprit(0, rounds: current.parts.count))
            }
        } else {
            homes.append(contentsOf: Array(repeating: Set<Int>(), count: later[0] - homes.count))
            homeGroups.append(contentsOf: Array(repeating: [StateSet](), count: later[0] - homeGroups.count))
            loopKeep = movesLeft(later[0])
            loops.search(graph: stuttering(keeping: loopKeep), fairness: stutteringPromises(keeping: loopKeep),
                         within: loopRegion(later[0]),
                         meeting: StateSet(members: (1..<graph.count + 1).map { state in !holds(later[0], state) }))
        }
    }

    // MARK: - The behavior that breaks a claim

    /// Whether the behavior that breaks `part` ends in a loop, not at the end of a path.
    func needsLoop(_ part: Int) -> Bool {
        Self.route(current.parts[part].kind, safetyPrefixes: prefixesCount(part, rounds: current.parts.count),
                   fairnessAvailable: true) != .safetyPrefix
    }

    /// Starts finding the behavior that breaks `part`, the part that decided the claim.
    private mutating func trace(_ part: Int) {
        phase = .tracing
        path = []
        loop = []
        edges = []
        group = []
        stops = []
        moves = []
        if Self.route(current.parts[part].kind, safetyPrefixes: prefixesCount(part, rounds: current.parts.count),
                      fairnessAvailable: true) == .safetyPrefix {
            leg = .fromStart
            paths.find(graph: graph, from: states(starts(of: part, rounds: current.parts.count)),
                       to: states(Set((1..<graph.count + 1).filter { state in
                           !holds(part, state) || !badMoves(part, from: state).isEmpty
                       })),
                       within: everywhere(), keeping: everyMove())
        } else {
            leg = .toLoop
            paths.find(graph: graph, from: states(setsOut(part)),
                       to: states(Self.lassoShape(current.parts[part].kind) == .none ? fairHomes : homes[part]),
                       within: states(Self.lassoShape(current.parts[part].kind) == .none
                                          ? Set(1..<graph.count + 1) : approach(part)), keeping: everyMove())
        }
    }

    @Outputs(of: \Self.paths)
    private mutating func pathFound(_ output: PathSearch.Output) {
        switch output {
        case .unreachable:
            // The judge saw the way; finding none is a contradiction.
            contradict()
        case .path(let trace):
            if leg == .toLoop {
                path = trace.path
                edges = trace.edges
                leg = .fromStart
                paths.find(graph: graph, from: states(starts(of: culprit(0, rounds: current.parts.count),
                                                             rounds: current.parts.count)
                                                         .intersection(firstLeg(culprit(0, rounds: current.parts.count)))),
                           to: states(entries(culprit(0, rounds: current.parts.count), into: trace.path[0])),
                           within: states(firstLeg(culprit(0, rounds: current.parts.count))), keeping: everyMove())
            } else if leg == .fromStart && path.isEmpty {
                // A broken `always` outside any conditional: the path to the bad state, or over the bad move.
                let part = culprit(0, rounds: current.parts.count)
                let last = trace.path[trace.path.count - 1]
                if holds(part, last) {
                    let move = badMoves(part, from: last)[0]
                    finishTrace(Trace(path: trace.path + [graph.targets[move - 1]], loop: [], edges: trace.edges + [move]))
                } else {
                    finishTrace(trace)
                }
            } else if leg == .fromStart {
                // A conditional always may have to cross a bad move, even one back to the same state.
                let part = culprit(0, rounds: current.parts.count)
                let last = trace.path[trace.path.count - 1]
                if current.parts[part].kind == .always && holds(part, path[0]) {
                    let move = badMoves(part, from: last).filter { edge in graph.targets[edge - 1] == path[0] }[0]
                    edges = trace.edges + [move] + edges
                    path = trace.path + path
                } else {
                    edges = trace.edges + edges
                    path = trace.path + Array(path.dropFirst())
                }
                leg = .around
                planLoop(culprit(0, rounds: current.parts.count), home: path[path.count - 1])
            } else {
                loop.append(contentsOf: Array(trace.path.dropFirst()))
                edges.append(contentsOf: trace.edges)
                if moves[0] != 0 {
                    loop.append(graph.targets[moves[0] - 1])
                    edges.append(moves[0])
                }
                stops = Array(stops.dropFirst())
                moves = Array(moves.dropFirst())
                if stops.isEmpty {
                    if loop.isEmpty {
                        loop.append(path[path.count - 1])
                        edges.append(0)
                    }
                    finishTrace(Trace(path: path, loop: loop, edges: edges))
                } else {
                    paths.find(graph: graph,
                               from: states([loop.isEmpty ? path[path.count - 1] : loop[loop.count - 1]]),
                               to: states([stops[0]]), within: states(group), keeping: loopKeep)
                }
            }
        }
    }

    /// Lays out the loop from `home`, in the fair group that holds it, and sets out for its first stop. When the loop
    /// the judge saw can't be laid out (no group holds `home`, nothing in it meets what `part` needs, or no move keeps
    /// a promise that needs one), says so instead.
    private mutating func planLoop(_ part: Int, home: Int) {
        loopKeep = movesLeft(part)
        let groups = Self.lassoShape(current.parts[part].kind) == .none ? fairGroups : homeGroups[part]
        let held = groups.filter { candidate in candidate.members[home - 1] }
        if held.isEmpty {
            contradict()
        } else {
            group = Set((1..<graph.count + 1).filter { state in held[0].members[state - 1] })
            let meets = Self.lassoShape(current.parts[part].kind) != .none && holds(part, home)
            if (meets && !(1..<graph.count + 1).contains { state in group.contains(state) && !holds(part, state) })
                || ((0..<promises.strong.count).contains { promise in
                    needsMove(promise) && !(0..<graph.targets.count).contains { edge in keeps(edge, promise) }
                }) {
                contradict()
            } else {
                layOutLoop(part, home: home, meets: meets)
            }
        }
    }

    /// The stops of the loop in `group` from `home`, and the way to the first.
    private mutating func layOutLoop(_ part: Int, home: Int, meets: Bool) {
        let meet = !meets ? [Int]()
            : [(1..<graph.count + 1).filter { state in group.contains(state) && !holds(part, state) }[0]]
        let kept = (0..<promises.strong.count).filter { promise in needsMove(promise) }
            .map { promise in (0..<graph.targets.count).filter { edge in keeps(edge, promise) }[0] }
        let rests = (0..<promises.strong.count).filter { promise in !needsMove(promise) && needsRest(promise) }
            .map { promise in resting(promise) }
        stops = meet + kept.map { edge in source(of: edge) } + rests + [home]
        moves = meet.map { _ in 0 } + kept.map { edge in edge + 1 } + rests.map { _ in 0 } + [0]
        paths.find(graph: graph, from: states([home]), to: states([stops[0]]), within: states(group), keeping: loopKeep)
    }

    /// The judge found a loop the behavior search can't lay out: stops, and says so.
    private mutating func contradict() {
        phase = .idle
        outputs.contradiction()
    }

    /// Reports the broken claim and its behavior, and waits for the holder to have the behavior confirmed.
    private mutating func finishTrace(_ trace: Trace) {
        phase = .reporting
        outputs.verdict(claim: ClaimID(number: number), status: .violated, trace: trace)
    }

    /// The holder has had the broken claim's behavior confirmed by the author's code. Never refuses: the holder
    /// says this from an output method.
    @Action mutating func reported() {
        if phase == .reporting { nextClaim() }
    }

    /// The part whose result decided `part`'s: itself, or for a conjunction or a conditional, its first broken part.
    func culprit(_ part: Int, rounds: Int) -> Int {
        rounds == 0 || (current.parts[part].kind != .conjunction && current.parts[part].kind != .conditional) ? part
            : culprit(current.parts[part].parts.filter { inner in
                status(of: inner, rounds: rounds - 1) == .violated
            }[0], rounds: rounds - 1)
    }

    /// One-based graph edges that break the always part at this state.
    func badMoves(_ part: Int, from state: Int) -> [Int] {
        (graph.offsets[state - 1]..<graph.offsets[state]).filter { edge in !current.parts[part].steps[edge] }
            .map { edge in edge + 1 }
    }

    /// Where the behavior that breaks the part sets out for its loop. For a liveness part: a start, or a state where
    /// the trigger holds, from which it stays where the goal is false when its shape says so. For an `always` inside
    /// a conditional: a state the bad move ends in.
    func setsOut(_ part: Int) -> Set<Int> {
        Self.lassoShape(current.parts[part].kind) == .none
            ? broken(part, from: reachable(starts(of: part, rounds: current.parts.count)))
            : (Self.lassoShape(current.parts[part].kind) == .negativeThroughout
                ? starts(of: part, rounds: current.parts.count).intersection(negative(part))
                : (Self.lassoShape(current.parts[part].kind) == .afterTrigger
                    ? reachable(starts(of: part, rounds: current.parts.count)).intersection(negative(part))
                        .filter { state in current.parts[part].trigger.members[state - 1] }
                    : (Self.lassoShape(current.parts[part].kind) == .triggeredThroughout
                        ? unanswered(starts(of: part, rounds: current.parts.count), part)
                            .filter { state in current.parts[part].trigger.members[state - 1] }
                        : starts(of: part, rounds: current.parts.count))))
    }

    /// The states the way from a start to where the behavior sets out may pass.
    func firstLeg(_ part: Int) -> Set<Int> {
        Self.lassoShape(current.parts[part].kind) == .triggeredThroughout ? negative(part) : Set(1..<graph.count + 1)
    }

    /// The states the way from a start ends in, just before `state` where the behavior sets out: `state` itself, or
    /// for an `always` part whose condition holds there, the sources of the bad moves into it.
    func entries(_ part: Int, into state: Int) -> Set<Int> {
        Self.lassoShape(current.parts[part].kind) != .none || !holds(part, state) ? [state]
            : Set((1..<graph.count + 1).filter { source in
                badMoves(part, from: source).contains { move in graph.targets[move - 1] == state }
            })
    }

    /// The state an edge leaves.
    func source(of edge: Int) -> Int { (1..<graph.count + 1).filter { state in graph.offsets[state] > edge }[0] }

    /// The edge stays in the loop's group and takes the promise's action.
    func keeps(_ edge: Int, _ promise: Int) -> Bool {
        loopKeep[edge] && group.contains(source(of: edge)) && group.contains(graph.targets[edge])
            && promises.takes[edge * promises.strong.count + promise]
    }

    func enabledIn(_ promise: Int) -> Set<Int> {
        group.filter { state in promises.enabled[(state - 1) * promises.strong.count + promise] }
    }

    /// The loop must take the promise's action: strong and enabled somewhere in the group, or weak and enabled all
    /// through it.
    func needsMove(_ promise: Int) -> Bool {
        promises.strong[promise] ? !enabledIn(promise).isEmpty : enabledIn(promise).count == group.count
    }

    /// A weak promise the loop keeps by passing a state where its action can't run.
    func needsRest(_ promise: Int) -> Bool { !promises.strong[promise] }

    func resting(_ promise: Int) -> Int {
        (1..<graph.count + 1).filter { state in group.contains(state) && !enabledIn(promise).contains(state) }[0]
    }

    func states(_ members: Set<Int>) -> StateSet {
        StateSet(members: (1..<graph.count + 1).map { state in members.contains(state) })
    }

    /// The claim's parts describe this graph: a value for every state and move, and every part after its holder.
    static func fits(_ claim: TemporalClaim, graph: StateGraph) -> Bool {
        !claim.parts.isEmpty && (0..<claim.parts.count).allSatisfy { part in
            claim.parts[part].holds.members.count == graph.count && claim.parts[part].trigger.members.count == graph.count
                && (claim.parts[part].steps.isEmpty || claim.parts[part].steps.count == graph.targets.count)
                && claim.parts[part].parts.allSatisfy { inner in inner > part && inner < claim.parts.count }
                && (claim.parts[part].kind != .conditional || claim.parts[part].parts.count == 2)
                && (claim.parts[part].kind != .always || claim.parts[part].steps.count == graph.targets.count)
                && (claim.parts[part].kind != .weakFairness || claim.parts[part].steps.count == graph.targets.count)
                && (claim.parts[part].kind != .strongFairness || claim.parts[part].steps.count == graph.targets.count)
        }
    }

    // MARK: - Temporal decision rules

    static func route(_ kind: TemporalKind, safetyPrefixes: Bool, fairnessAvailable: Bool) -> TemporalPlan {
        kind == TemporalKind.conjunction ? TemporalPlan.conjunction
            : (kind == TemporalKind.always && safetyPrefixes ? TemporalPlan.safetyPrefix
                : (!fairnessAvailable ? TemporalPlan.unavailable
                    : (kind == TemporalKind.always ? TemporalPlan.fairTransition
                        : (kind == TemporalKind.conditional ? TemporalPlan.conditional : TemporalPlan.lasso))))
    }

    static func select(previous: TemporalStatus, child: TemporalStatus, conditional: Bool) -> TemporalSelection {
        child == TemporalStatus.violated || (conditional && child == TemporalStatus.unavailable) ? TemporalSelection.stop
            : (child == TemporalStatus.unavailable || (conditional && child == TemporalStatus.satisfied)
                || (child == TemporalStatus.vacuous && previous == TemporalStatus.none)
                ? TemporalSelection.replace : TemporalSelection.keep)
    }

    static func lassoShape(_ kind: TemporalKind) -> TemporalLassoShape {
        kind == TemporalKind.eventually ? TemporalLassoShape.negativeThroughout
            : (kind == TemporalKind.alwaysEventually ? TemporalLassoShape.negativeCycle
                : (kind == TemporalKind.eventuallyAlways ? TemporalLassoShape.visitsNegative
                    : (kind == TemporalKind.leadsTo ? TemporalLassoShape.afterTrigger
                        : (kind == TemporalKind.eventuallyIfEver ? TemporalLassoShape.triggeredThroughout
                            : (kind == TemporalKind.weakFairness ? TemporalLassoShape.negativeCycle
                                : (kind == TemporalKind.strongFairness ? TemporalLassoShape.visitsNegative
                                    : TemporalLassoShape.none))))))
    }

    static func fairnessShape(isStrong: Bool) -> TemporalLassoShape {
        isStrong ? TemporalLassoShape.visitsNegative : TemporalLassoShape.negativeCycle
    }

    static func conjunctionCompletion(safetyPrefixes: Bool, fairnessAvailable: Bool) -> TemporalPlan {
        safetyPrefixes ? TemporalPlan.safetyPrefix
            : (fairnessAvailable ? TemporalPlan.fairTransition : TemporalPlan.unavailable)
    }

    static func nonviolating(safetyPrefixes: Bool, fairnessAvailable: Bool, hasBehavior: Bool) -> TemporalStatus {
        safetyPrefixes ? TemporalStatus.satisfied
            : (!fairnessAvailable ? TemporalStatus.unavailable
                : (hasBehavior ? TemporalStatus.satisfied : TemporalStatus.vacuous))
    }

    static func witnessResult(hasWitness: Bool, hasBehavior: Bool) -> TemporalStatus {
        hasWitness ? TemporalStatus.violated : (hasBehavior ? TemporalStatus.satisfied : TemporalStatus.vacuous)
    }

    static func behavior(rootsExist: Bool, fairnessEmpty: Bool) -> TemporalBehavior {
        !rootsExist ? TemporalBehavior.absent
            : (fairnessEmpty ? TemporalBehavior.stuttering : TemporalBehavior.components)
    }

    // MARK: - The graph as fairness sees it

    /// Every state, as a set.
    func everywhere() -> StateSet { StateSet(members: Array(repeating: true, count: graph.count)) }

    func everyMove() -> [Bool] { Array(repeating: true, count: graph.targets.count) }

    /// The moves a behavior that breaks the part may loop on: all of them, but for a fairness part, none that keeps
    /// its promise.
    func movesLeft(_ part: Int) -> [Bool] {
        current.parts[part].kind == .weakFairness || current.parts[part].kind == .strongFairness
            ? current.parts[part].steps.map { takes in !takes } : everyMove()
    }

    /// The graph with only the moves in `keep`, and a stutter move from every state to itself after them: a behavior
    /// may stop moving.
    func stuttering(keeping keep: [Bool]) -> StateGraph {
        StateGraph(count: graph.count,
                   offsets: (0..<graph.count + 1).map { state in
                       (0..<graph.offsets[state]).filter { edge in keep[edge] }.count + state
                   },
                   targets: (1..<graph.count + 1).flatMap { state in
                       (graph.offsets[state - 1]..<graph.offsets[state]).filter { edge in keep[edge] }
                           .map { edge in graph.targets[edge] } + [state]
                   },
                   initial: graph.initial)
    }

    /// The promises over `stuttering(keeping:)`: a stutter move takes no promise's action.
    func stutteringPromises(keeping keep: [Bool]) -> Fairness {
        Fairness(strong: promises.strong,
                 takes: (1..<graph.count + 1).flatMap { state in
                     (graph.offsets[state - 1]..<graph.offsets[state]).filter { edge in keep[edge] }
                         .flatMap { edge in
                             (0..<promises.strong.count).map { promise in
                                 promises.takes[edge * promises.strong.count + promise]
                             }
                         } + Array(repeating: false, count: promises.strong.count)
                 },
                 enabled: promises.enabled)
    }

    // MARK: - Judging a claim's parts

    func holds(_ part: Int, _ state: Int) -> Bool { current.parts[part].holds.members[state - 1] }

    func isLiveness(_ part: Int) -> Bool {
        Self.lassoShape(current.parts[part].kind) != .none
    }

    /// The states the liveness part's condition is false in.
    func negative(_ part: Int) -> Set<Int> { Set((1..<graph.count + 1).filter { state in !holds(part, state) }) }

    /// Where a behavior that breaks the liveness part loops: where its goal is false, or anywhere when it must only
    /// pass such a state again and again.
    func loopRegion(_ part: Int) -> StateSet {
        StateSet(members: (1..<graph.count + 1).map { state in
            Self.lassoShape(current.parts[part].kind) == .visitsNegative || !holds(part, state)
        })
    }

    /// The states a behavior that breaks the liveness part passes on its way to its loop: where the goal is false
    /// for a part that must stay unanswered, anywhere otherwise.
    func approach(_ part: Int) -> Set<Int> {
        Self.lassoShape(current.parts[part].kind) == .negativeCycle
            || Self.lassoShape(current.parts[part].kind) == .visitsNegative
            ? Set(1..<graph.count + 1) : negative(part)
    }

    /// The part that holds `part`, or minus one for the whole claim.
    func holder(of part: Int) -> Int {
        let holders = (0..<part).filter { above in current.parts[above].parts.contains(part) }
        return holders.isEmpty ? -1 : holders[0]
    }

    /// The states a part is judged from: the model's starts, split by every conditional above it.
    func starts(of part: Int, rounds: Int) -> Set<Int> {
        rounds == 0 || holder(of: part) < 0 ? Set(graph.initial)
            : split(starts(of: holder(of: part), rounds: rounds - 1), for: part, by: holder(of: part))
    }

    /// A conditional sends the starts where its condition holds to its first branch and the rest to its second.
    func split(_ starts: Set<Int>, for part: Int, by holder: Int) -> Set<Int> {
        current.parts[holder].kind != .conditional ? starts
            : starts.filter { state in holds(holder, state) == (current.parts[holder].parts[0] == part) }
    }

    /// A part outside every conditional may be broken by a finite prefix; inside one, only a fair behavior counts.
    func prefixesCount(_ part: Int, rounds: Int) -> Bool {
        rounds == 0 || holder(of: part) < 0 ? true
            : current.parts[holder(of: part)].kind != .conditional && prefixesCount(holder(of: part), rounds: rounds - 1)
    }

    /// The states `seen` reaches inside `allowed` by at most `rounds` moves.
    func reach(_ seen: Set<Int>, inside allowed: Set<Int>, rounds: Int) -> Set<Int> {
        spread(seen, frontier: seen, inside: allowed, rounds: rounds)
    }

    /// `seen`, grown round by round by the moves out of the states the last round added (`frontier`), until a round
    /// adds nothing: as deep as the graph is, not as large, and each move followed once.
    func spread(_ seen: Set<Int>, frontier: Set<Int>, inside allowed: Set<Int>, rounds: Int) -> Set<Int> {
        let next = Set(frontier.flatMap { source in
            (graph.offsets[source - 1]..<graph.offsets[source]).map { edge in graph.targets[edge] }
        }).filter { state in allowed.contains(state) && !seen.contains(state) }
        return rounds == 0 || next.isEmpty ? seen
            : spread(seen.union(next), frontier: next, inside: allowed, rounds: rounds - 1)
    }

    /// Every state reachable from `seen`.
    func reachable(_ seen: Set<Int>) -> Set<Int> {
        reach(seen, inside: Set(1..<graph.count + 1), rounds: graph.count)
    }

    /// The states reachable from `seen` while the part's condition stays false.
    func unanswered(_ seen: Set<Int>, _ part: Int) -> Set<Int> {
        reach(seen.intersection(negative(part)), inside: negative(part), rounds: graph.count)
    }

    /// Some behavior from the part's starts is fair.
    func hasBehavior(_ part: Int) -> Bool {
        Self.behavior(rootsExist: !starts(of: part, rounds: current.parts.count).isEmpty,
                               fairnessEmpty: promises.strong.isEmpty) == .stuttering
            || (Self.behavior(rootsExist: !starts(of: part, rounds: current.parts.count).isEmpty,
                                       fairnessEmpty: promises.strong.isEmpty) == .components
                && !reachable(starts(of: part, rounds: current.parts.count)).isDisjoint(with: fairHomes))
    }

    /// The moves from `sources` that break the `always` part, as the states they end in; a stutter move counts.
    func broken(_ part: Int, from sources: Set<Int>) -> Set<Int> {
        Set(sources.filter { state in !holds(part, state) }).union(Set(sources.flatMap { source in
            (graph.offsets[source - 1]..<graph.offsets[source]).filter { edge in !current.parts[part].steps[edge] }
                .map { edge in graph.targets[edge] }
        }))
    }

    /// The `always` part is broken at a state or move some start reaches.
    func brokenPrefix(_ part: Int) -> Bool {
        !broken(part, from: reachable(starts(of: part, rounds: current.parts.count))).isEmpty
    }

    /// A move that breaks the `always` part is followed by a fair behavior.
    func brokenFairly(_ part: Int) -> Bool {
        !reachable(broken(part, from: reachable(starts(of: part, rounds: current.parts.count)))).isDisjoint(with: fairHomes)
    }

    /// The states from which a behavior that breaks the liveness part sets out for its loop.
    func departures(_ part: Int) -> Set<Int> {
        Self.lassoShape(current.parts[part].kind) == .negativeThroughout
            ? unanswered(starts(of: part, rounds: current.parts.count), part)
            : (Self.lassoShape(current.parts[part].kind) == .afterTrigger
                ? unanswered(reachable(starts(of: part, rounds: current.parts.count))
                    .filter { state in current.parts[part].trigger.members[state - 1] }, part)
                : (Self.lassoShape(current.parts[part].kind) == .triggeredThroughout
                    ? unanswered(unanswered(starts(of: part, rounds: current.parts.count), part)
                        .filter { state in current.parts[part].trigger.members[state - 1] }, part)
                    : reachable(starts(of: part, rounds: current.parts.count))))
    }

    /// Combines a compound part's results, the `left` last of them still to read, after `pending`, the way
    /// `Self.select` says: a stop decides, a replacement becomes the pending result.
    func combined(_ results: [TemporalStatus], left: Int, pending: TemporalStatus, conditional: Bool) -> TemporalStatus {
        left == 0 ? pending
            : (Self.select(previous: pending, child: results[results.count - left], conditional: conditional)
                == .stop ? results[results.count - left]
                : combined(results, left: left - 1,
                           pending: Self.select(previous: pending, child: results[results.count - left],
                                                         conditional: conditional) == .replace
                               ? results[results.count - left] : pending,
                           conditional: conditional))
    }

    /// A conditional's result from the branches that some start takes.
    func branchesDecided(_ part: Int, results: [TemporalStatus]) -> TemporalStatus {
        combined(taken(part, results: results), left: taken(part, results: results).count, pending: .none, conditional: true)
    }

    func taken(_ part: Int, results: [TemporalStatus]) -> [TemporalStatus] {
        (0..<results.count).filter { branch in
            !starts(of: current.parts[part].parts[branch], rounds: current.parts.count).isEmpty
        }.map { branch in results[branch] }
    }

    /// A conjunction with no deciding part holds, or holds only if a fair behavior exists.
    func completed(_ part: Int, pending: TemporalStatus) -> TemporalStatus {
        pending != .none ? pending
            : Self.nonviolating(safetyPrefixes: prefixesCount(part, rounds: current.parts.count),
                                         fairnessAvailable: true, hasBehavior: hasBehavior(part))
    }

    /// The part's result, from its parts' results.
    func status(of part: Int, rounds: Int) -> TemporalStatus {
        rounds == 0 ? .unavailable
            : judged(part, results: current.parts[part].parts.map { inner in status(of: inner, rounds: rounds - 1) })
    }

    func judged(_ part: Int, results: [TemporalStatus]) -> TemporalStatus {
        switch Self.route(current.parts[part].kind,
                                   safetyPrefixes: prefixesCount(part, rounds: current.parts.count),
                                   fairnessAvailable: true) {
        case .safetyPrefix: brokenPrefix(part) ? .violated : .satisfied
        case .fairTransition: Self.witnessResult(hasWitness: brokenFairly(part), hasBehavior: hasBehavior(part))
        case .lasso:
            Self.witnessResult(hasWitness: !reach(departures(part), inside: approach(part), rounds: graph.count)
                .isDisjoint(with: homes[part]), hasBehavior: hasBehavior(part))
        case .conjunction: completed(part, pending: combined(results, left: results.count, pending: .none, conditional: false))
        case .conditional:
            branchesDecided(part, results: results) == .none
                ? Self.witnessResult(hasWitness: false, hasBehavior: false) : branchesDecided(part, results: results)
        case .unavailable: .unavailable
        }
    }

    /// Claims are decided one at a time, in order, each once.
    @Invariant var claimsInOrder: Bool { number <= claims }

    /// Every part judged so far has its loops, and only a liveness part has any.
    @Invariant var loopsOnlyForLiveness: Bool {
        homes.count <= current.parts.count
            && (0..<homes.count).allSatisfy { part in homes[part].isEmpty || isLiveness(part) }
    }
}
