import SwiftTLA
import SwiftTLAMacros

/// Judge one temporal formula on the finished graph. The caller supplies only
/// predicate observations, and only for the region and branch we ask about.
/// All paths, SCCs and fair cycles are found by the owned searches.
@TLAModel
struct TemporalJudge {
    @Outputs enum Output: Hashable, Sendable {
        case evaluate(index: Int, on: StateSet, safety: Bool)
        case trigger(index: Int, on: StateSet)
        case answer(result: TemporalResult)
    }

    enum Phase: String, CaseIterable, Sendable {
        case idle, enter, returning, skipping, reading, reachable, population, triggerRegion, readTrigger
        case afterTrigger, restricted, filtering, searching, nextMove, path, suffix, safetyLayer
    }

    @Owned private(set) var paths = PathSearch()
    @Owned private(set) var loops = FairLoopSearch()
    @Owned private(set) var lassos = LassoSearch()

    private(set) var phase: Phase = .idle
    private(set) var asking = false
    private(set) var cycleRegion: [Bool] = []
    private(set) var input = TemporalGraph(graph: StateGraph(count: 0, offsets: [0], targets: [], initial: []),
        fairness: Fairness(strong: [], takes: [], enabled: []), stateRanks: [], actionRanks: [])
    private(set) var formula: [TemporalClause] = []
    private(set) var safety = false
    private(set) var available = false
    private(set) var stack: [TemporalFrame] = []
    private(set) var cursor = 0
    private(set) var skipping = 0
    private(set) var returning = false
    private(set) var current = 0
    private(set) var roots: [Int] = []
    private(set) var reachable: [Bool] = []
    private(set) var node = TemporalNode(kind: .all, children: 0, states: [], moves: [], trigger: [])
    private(set) var negative: [Bool] = []
    private(set) var triggers: [Bool] = []
    private(set) var inhabited = false
    private(set) var fair: [Set<Int>] = []
    private(set) var rejected: [Set<Int>] = []
    private(set) var offsets: [Int] = [0]
    private(set) var targets: [Int] = []
    private(set) var takes: [Bool] = []
    private(set) var source = 0
    private(set) var edge = 0
    /// Root index for separate prefix searches, or completed layer count in a single-root safety scan.
    private(set) var start = 0
    private(set) var suffix = Trace(path: [], loop: [], edges: [])
    private(set) var best = Trace(path: [], loop: [], edges: [])
    private(set) var result = TemporalResult(status: .satisfied, trace: Trace(path: [], loop: [], edges: []),
        conjunct: 0, fair: [], rejected: [], reportsFairness: false)

    var allStates: [Bool] { Array(repeating: true, count: input.graph.count) }
    var allMoves: [Bool] { Array(repeating: true, count: input.graph.targets.count) }
    var emptyTrace: Trace { Trace(path: [], loop: [], edges: []) }

    func simple(_ status: TemporalStatus) -> TemporalResult {
        TemporalResult(status: status, trace: emptyTrace, conjunct: 0, fair: [], rejected: [], reportsFairness: false)
    }

    @Action mutating func judge(input: TemporalGraph, formula: [TemporalClause], safetyPrefixes: Bool, fairnessAvailable: Bool) {
        self.input = input
        self.formula = formula
        safety = safetyPrefixes
        available = fairnessAvailable
        roots = input.graph.initial
        stack = []
        cursor = 1
        skipping = 0
        phase = .enter
    }

    @Process private static func run() async throws {
        while true { try await advance() }
    }

    @Step private mutating func advance() throws {
        try #when(asking || phase == .enter || phase == .returning || phase == .skipping
            || phase == .nextMove || phase == .filtering || phase == .safetyLayer)
        if asking {
            if phase == .reachable {
                paths.reach(graph: input.graph, from: StateSet(members: (1..<input.graph.count + 1).map { state in roots.contains(state) }),
                            within: StateSet(members: allStates))
            } else if phase == .triggerRegion || phase == .afterTrigger {
                let from = phase == .triggerRegion
                    ? (1..<input.graph.count + 1).map { state in roots.contains(state) && negative[state - 1] } : triggers
                paths.reach(graph: input.graph, from: StateSet(members: from), within: StateSet(members: negative))
            } else if phase == .population {
                loops.search(graph: input.graph, fairness: input.fairness, within: StateSet(members: reachable),
                             meeting: StateSet(members: reachable))
            } else if phase == .restricted {
                let promise = node.kind == .weakPromise || node.kind == .strongPromise
                let graph = promise ? StateGraph(count: input.graph.count, offsets: offsets, targets: targets, initial: roots) : input.graph
                let fairness = promise ? Fairness(strong: input.fairness.strong, takes: takes, enabled: input.fairness.enabled) : input.fairness
                loops.search(graph: graph, fairness: fairness, within: StateSet(members: cycleRegion), meeting: StateSet(members: cycleRegion))
            } else if phase == .path && safety && roots.count == 1 {
                paths.prefix(destination: source)
            } else if phase == .path {
                let from = roots[start - 1]
                paths.find(graph: input.graph, from: StateSet(members: (1..<input.graph.count + 1).map { state in from == state }),
                           to: StateSet(members: (1..<input.graph.count + 1).map { state in source == state }),
                           within: StateSet(members: allStates), keeping: allMoves)
            } else {
                let from = phase == .suffix ? [edge == 0 || edge > input.graph.offsets[source] ? source : input.graph.targets[edge - 1]] : roots
                let graph = StateGraph(count: input.graph.count, offsets: input.graph.offsets,
                    targets: input.graph.targets, initial: prefixRoots(from))
                let question = TemporalGraph(graph: graph, fairness: input.fairness,
                    stateRanks: input.stateRanks, actionRanks: input.actionRanks)
                // This leaf goes directly from reachable to group judgment. Its prefix
                // keeps every state and every physical move, in the reach traversal's order.
                if phase == .searching && node.kind == .alwaysEventually && graph.initial.count == 1
                    && paths.from == graph.initial && paths.graph == input.graph && paths.collecting
                    && !paths.within.contains(false) && !paths.keeping.contains(false) {
                    try lassos.reuse(input: question, groups: fair, region: region(),
                                     queue: paths.queue, ends: paths.ends, parent: paths.parent, via: paths.via)
                } else {
                    lassos.find(input: question, groups: fair, region: region())
                }
            }
            asking = false
        } else if phase == .enter {
            current = cursor
            cursor += 1
            enter()
        } else if phase == .returning {
            finishChild()
        } else if phase == .skipping {
            if skipping > 0 {
                skipping = skipping - 1 + formula[cursor - 1].children
                cursor += 1
            } else {
                phase = returning ? .returning : .enter
            }
        } else if phase == .filtering {
            filterRow()
        } else if phase == .safetyLayer {
            selectSafety(queue: paths.queue, ends: paths.ends)
        } else {
            nextMove()
        }
    }

    private mutating func enter() {
        let clause = formula[current - 1]
        if clause.kind == .all && clause.children > 0 {
            stack.append(TemporalFrame(node: current, completed: 0, roots: roots, alternate: [],
                                       pending: simple(.satisfied), selected: false, safety: safety))
            phase = .enter
        } else if clause.kind == .all && safety {
            finish(simple(.satisfied))
        } else if clause.kind == .collected && safety {
            // The complete arrival fold needs no further graph search or predicate region.
            ask([])
        } else if !available && !(clause.kind == .always && safety) {
            skip(clause.children, returning: true)
            result = simple(.unavailable)
        } else if clause.kind == .conditional {
            ask((1..<input.graph.count + 1).map { state in roots.contains(state) })
        } else if clause.kind == .weakPromise || clause.kind == .strongPromise {
            ask(allStates)
        } else {
            phase = .reachable
            asking = true
        }
    }

    private mutating func finish(_ answer: TemporalResult) {
        result = answer
        phase = .returning
    }

    private mutating func skip(_ count: Int, returning: Bool) {
        skipping = count
        self.returning = returning
        phase = .skipping
    }

    private mutating func finishChild() {
        if stack.isEmpty {
            phase = .idle
            outputs.answer(result: result)
        } else {
            let frame = stack[stack.count - 1]
            stack.removeLast()
            current = frame.node
            roots = frame.roots
            safety = frame.safety
            let clause = formula[current - 1]
            let conditional = clause.kind == .conditional
            let index = frame.completed + 1
            let stop = result.status == .violated || (conditional && result.status == .unavailable)
            let replace = stop || result.status == .unavailable || (conditional && result.status == .satisfied)
                || (result.status == .vacuous && !frame.selected)
            let chosen = replace ? TemporalResult(status: result.status, trace: result.trace,
                conjunct: conditional ? result.conjunct : index, fair: result.fair, rejected: result.rejected,
                reportsFairness: result.reportsFairness) : frame.pending
            if stop || (conditional && frame.alternate.isEmpty) {
                result = chosen
                skip(clause.children - index, returning: true)
            } else if index == clause.children {
                if replace || frame.selected {
                    finish(chosen)
                } else if safety || !available {
                    finish(simple(safety ? .satisfied : .unavailable))
                } else {
                    phase = .reachable
                    asking = true
                }
            } else {
                stack.append(TemporalFrame(node: current, completed: index, roots: roots, alternate: [],
                                           pending: chosen, selected: replace || frame.selected, safety: safety))
                if conditional {
                    roots = frame.alternate
                    safety = false
                }
                phase = .enter
            }
        }
    }

    private mutating func ask(_ mask: [Bool]) {
        phase = .reading
        outputs.evaluate(index: current, on: StateSet(members: mask), safety: safety)
    }

    /// Consume an arrival result only for the requested unfiltered safety leaf.
    /// The enclosing Checker independently confirms the selected physical path.
    @Action mutating func collected(prefix: Trace) throws {
        try #when(phase == .reading && safety && formula[current - 1].kind == .collected)
        try #when(prefix.loop.isEmpty && (prefix.path.isEmpty ? prefix.edges.isEmpty
            : (prefix.path.count == prefix.edges.count + 1 && roots.contains(prefix.path[0]))))
        finish(TemporalResult(status: prefix.path.isEmpty ? .satisfied : .violated, trace: prefix,
            conjunct: 0, fair: [], rejected: [], reportsFairness: false))
    }

    @Action mutating func evaluated(_ node: TemporalNode) throws {
        try #when(phase == .reading || phase == .readTrigger)
        try #when(node.kind != .collected && node.kind == formula[current - 1].kind)
        try #when(node.children == formula[current - 1].children)
        try #when(phase == .readTrigger || node.kind == .conditional || node.kind == .all
                  || node.kind == .fairBehavior || node.states.count == input.graph.count)
        try #when((node.kind != .always && node.kind != .weakPromise && node.kind != .strongPromise)
                  || node.moves.count == input.graph.targets.count)
        try #when((phase != .readTrigger && node.kind != .conditional && node.kind != .leadsTo
                   && node.kind != .weakPromise && node.kind != .strongPromise)
                  || node.trigger.count == input.graph.count)
        if phase == .readTrigger {
            after(node.trigger)
        } else if node.kind == .conditional {
            let yes = roots.filter { state in node.trigger[state - 1] }
            let no = roots.filter { state in !node.trigger[state - 1] }
            stack.append(TemporalFrame(node: current, completed: yes.isEmpty ? 1 : 0, roots: roots,
                alternate: yes.isEmpty ? [] : no, pending: simple(.vacuous), selected: false, safety: safety))
            safety = false
            roots = yes.isEmpty ? no : yes
            skip(yes.isEmpty ? 1 : 0, returning: false)
        } else {
            self.node = node
            if node.kind == .weakPromise || node.kind == .strongPromise {
                offsets = [0]
                targets = []
                takes = []
                phase = .filtering
            } else if node.kind == .always && safety {
                beginMoves()
            } else {
                population()
            }
        }
    }

    private mutating func population() {
        phase = .population
        asking = true
    }

    private mutating func restrictTo(_ mask: [Bool]) {
        phase = .restricted
        cycleRegion = mask
        asking = true
    }

    /// The promise under test only excludes actions from the loop. Enabledness of
    /// the other promises remains the one observed before removing those moves.
    private mutating func filterRow() {
        let row = offsets.count
        if row <= input.graph.count {
            let width = input.fairness.strong.count
            let kept = (input.graph.offsets[row - 1]..<input.graph.offsets[row]).filter { move in !node.moves[move] }
            targets.append(contentsOf: kept.map { move in input.graph.targets[move] })
            takes.append(contentsOf: (0..<kept.count * width).map { bit in
                input.fairness.takes[kept[bit / width] * width + bit % width]
            })
            offsets.append(targets.count)
        } else {
            restrictTo(node.kind == .weakPromise ? node.states : allStates)
        }
    }

    @Outputs(of: \Self.loops)
    private mutating func grouped(_ output: FairLoopSearch.Output) {
        switch output {
        case .found(let groups, let rejected):
            fair = groups
            self.rejected = rejected
            if phase == .population {
                inhabited = !groups.isEmpty
                classify()
            } else {
                search()
            }
        }
    }

    private mutating func classify() {
        let kind = formula[current - 1].kind
        if kind == .all || kind == .fairBehavior {
            conclude(emptyTrace)
        } else if kind == .always {
            beginMoves()
        } else {
            negative = (1..<input.graph.count + 1).map { state in reachable[state - 1] && !node.states[state - 1] }
            triggers = []
            if kind == .eventuallyAlways {
                search()
            } else if kind == .leadsTo {
                after(node.trigger)
            } else if kind == .eventuallyIfEver {
                phase = .triggerRegion
                asking = true
            } else {
                restrictTo(negative)
            }
        }
    }

    private mutating func after(_ trigger: [Bool]) {
        let active = (1..<input.graph.count + 1).map { state in trigger[state - 1] && negative[state - 1] }
        triggers = active
        phase = .afterTrigger
        asking = true
    }

    func region() -> LassoRegion {
        let kind = node.kind
        let promise = kind == .weakPromise || kind == .strongPromise
        let needsTrigger = kind == .leadsTo || kind == .eventuallyIfEver
        let stays = kind == .eventually || kind == .eventuallyIfEver
        let allowed = promise ? node.moves.map { took in !took } : allMoves
        let stutter = promise ? node.trigger.map { took in !took } : allStates
        let visit = kind == .strongPromise ? node.states : (kind == .eventuallyAlways ? negative : [])
        return LassoRegion(first: stays ? negative : allStates, via: needsTrigger ? triggers : [],
            second: needsTrigger ? negative : allStates, visit: visit, allowed: allowed, stutter: stutter)
    }

    func prefixRoots(_ from: [Int]) -> [Int] {
        node.kind == .eventually || node.kind == .eventuallyIfEver ? from.filter { state in negative[state - 1] } : from
    }

    private mutating func search() {
        phase = node.kind == .always ? .suffix : .searching
        asking = true
    }

    private mutating func conclude(_ trace: Trace) {
        let status = trace.path.isEmpty ? (inhabited ? TemporalStatus.satisfied : TemporalStatus.vacuous) : TemporalStatus.violated
        finish(TemporalResult(status: status, trace: trace, conjunct: 0, fair: fair, rejected: rejected, reportsFairness: true))
    }

    private mutating func beginMoves() {
        best = emptyTrace
        let single = safety && roots.count == 1
        source = single ? 0 : 1
        edge = 0
        start = 0
        phase = single ? .safetyLayer : .nextMove
    }

    /// The unrestricted reach that supplied this leaf already has the first path to
    /// every source. An edge failure costs one more step than its source, so compare
    /// it with state failures in the next layer before breaking ties by source ID.
    private mutating func selectSafety(queue: [Int], ends: [Int]) {
        let lower = start == 0 ? 0 : ends[start - 1]
        let upper = start == ends.count ? lower : ends[start]
        let layer = Set((lower..<upper).map { index in queue[index] })
        let failed = layer.filter { state in !node.states[state - 1] }.sorted()
        if source != 0 || !failed.isEmpty {
            if source == 0 || (!failed.isEmpty && failed[0] < source) {
                source = failed[0]
                edge = 0
            }
            phase = .path
            asking = true
        } else if start == ends.count {
            finish(simple(.satisfied))
        } else {
            let origins = layer.filter { state in
                (input.graph.offsets[state - 1]..<input.graph.offsets[state]).contains { slot in !node.moves[slot] }
            }.sorted()
            if !origins.isEmpty {
                source = origins[0]
                let first = input.graph.offsets[source - 1]
                let last = input.graph.offsets[source]
                let failures = (first..<last).filter { slot in !node.moves[slot] }
                edge = failures[0] + 1
            }
            start += 1
        }
    }

    /// Edge zero selects the state predicate in a safety check. In a temporal
    /// check it is the implicit stutter, tried after that source's explicit edges.
    private mutating func nextMove() {
        if source > input.graph.count {
            if safety {
                finish(TemporalResult(status: best.path.isEmpty ? .satisfied : .violated, trace: best,
                    conjunct: 0, fair: [], rejected: [], reportsFairness: false))
            } else {
                conclude(best)
            }
        } else if !reachable[source - 1] {
            advanceSource()
        } else if start > 0 {
            askPath()
        } else {
            let from = input.graph.offsets[source - 1]
            let end = input.graph.offsets[source]
            if edge == 0 && !safety && from < end {
                edge = from + 1
            }
            let slot = edge > end ? 0 : edge
            let holds = slot == 0 ? node.states[source - 1] : node.moves[slot - 1]
            if holds || (!safety && fair.isEmpty) {
                advanceEdge()
            } else if safety {
                start = 1
                askPath()
            } else {
                search()
            }
        }
    }

    private mutating func advanceSource() {
        source += 1
        edge = 0
        phase = .nextMove
    }

    private mutating func advanceEdge() {
        let end = input.graph.offsets[source]
        if (safety && edge == end) || edge > end || (!safety && edge == 0) {
            advanceSource()
        } else if edge == 0 {
            edge = input.graph.offsets[source - 1] + 1
            if edge > end { advanceSource() }
        } else {
            edge += 1
        }
        phase = .nextMove
    }

    private mutating func askPath() {
        if start > roots.count {
            start = 0
            if safety { advanceSource() } else { advanceEdge() }
        } else {
            phase = .path
            asking = true
        }
    }

    @Outputs(of: \Self.lassos)
    private mutating func selected(_ output: LassoSearch.Output) {
        switch output {
        case .answer(let trace):
            if phase == .suffix {
                if trace.path.isEmpty {
                    advanceEdge()
                } else {
                    suffix = trace
                    start = 1
                    phase = .nextMove
                }
            } else {
                conclude(trace)
            }
        }
    }

    @Outputs(of: \Self.paths)
    private mutating func walked(_ output: PathSearch.Output) {
        switch output {
        case .reached(let found):
            if phase == .triggerRegion {
                phase = .readTrigger
                outputs.trigger(index: current, on: found)
            } else if phase == .afterTrigger {
                restrictTo(found.members)
            } else {
                reachable = found.members
                let kind = formula[current - 1].kind
                if kind == .all || kind == .fairBehavior {
                    population()
                } else {
                    ask(reachable)
                }
            }
        case .unreachable:
            start += 1
            phase = .nextMove
        case .path(let trace):
            if safety {
                let path = edge == 0 ? trace.path : trace.path + [input.graph.targets[edge - 1]]
                if best.path.isEmpty || path.count < best.path.count {
                    best = Trace(path: path, loop: [], edges: edge == 0 ? trace.edges : trace.edges + [edge])
                }
            } else {
                let move = edge > input.graph.offsets[source] ? 0 : edge
                let candidate = Trace(path: trace.path + suffix.path, loop: suffix.loop,
                                      edges: trace.edges + [move] + suffix.edges)
                if TemporalOrder.prefers(candidate, over: best, states: input.stateRanks, actions: input.actionRanks) {
                    best = candidate
                }
            }
            if safety && roots.count == 1 {
                finish(TemporalResult(status: .violated, trace: best, conjunct: 0, fair: [], rejected: [], reportsFairness: false))
            } else {
                start += 1
                phase = .nextMove
            }
        }
    }

    @Invariant var verdictHasEvidence: Bool {
        phase != .returning || ((result.status == .violated) == !result.trace.path.isEmpty
            && (result.trace.path.isEmpty || result.trace.path.count + result.trace.loop.count == result.trace.edges.count + 1)
            && (result.status != .vacuous || result.trace.path.isEmpty))
    }

    @Invariant var readsAnExistingNode: Bool {
        (phase != .reading && phase != .readTrigger) || (current > 0 && current <= formula.count)
    }
}
