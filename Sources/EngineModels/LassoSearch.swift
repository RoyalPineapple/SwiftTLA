import SwiftTLA
import SwiftTLAMacros

/// Which fair walk has the shortest lead-in, then the shortest loop?
/// For each fair group, keep only its internal moves and append an implicit
/// stutter to each row. Ask for the shortest fair cycle through each root.
/// A prefix may have to visit a trigger before it stays in the response region.
@TLAModel
struct LassoSearch {
    @Outputs enum Output: Hashable, Sendable {
        /// An empty path means no witness.
        case answer(trace: Trace)
    }

    enum Phase: String, CaseIterable, Sendable {
        case idle, group, row, root, cycle, prefix, first, second
    }

    @Owned private(set) var cycles = FairCycleSearch()
    @Owned private(set) var paths = PathSearch()

    private(set) var phase: Phase = .idle
    private(set) var graph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    private(set) var fairness = Fairness(strong: [], takes: [], enabled: [])
    private(set) var stateRanks: [Int] = []
    private(set) var actionRanks: [Int] = []
    private(set) var region = LassoRegion(first: [], via: [], second: [], visit: [], allowed: [], stutter: [])
    private(set) var groups: [Set<Int>] = []
    private(set) var group = 0
    private(set) var roots: [Int] = []
    private(set) var oneMove: Set<Int> = []
    private(set) var required: [Bool] = []
    private(set) var offsets: [Int] = [0]
    private(set) var targets: [Int] = []
    /// The original edge number of each retained move. Zero denotes stuttering.
    private(set) var moves: [Int] = []
    private(set) var takes: [Bool] = []
    private(set) var root = 0
    private(set) var starts: [Int] = []
    private(set) var start = 0
    private(set) var triggers: [Int] = []
    private(set) var trigger = 0
    private(set) var first = Trace(path: [], loop: [], edges: [])
    private(set) var loop: [Int] = []
    private(set) var loopMoves: [Int] = []
    private(set) var best = Trace(path: [], loop: [], edges: [])

    var unrestrictedStart: Bool {
        starts.count == 1 && region.via.isEmpty && region.visit.isEmpty
            && !region.first.contains(false) && !region.second.contains(false) && !region.allowed.contains(false) && !region.stutter.contains(false)
    }

    @Action mutating func find(input: TemporalGraph, groups: [Set<Int>], region: LassoRegion) {
        graph = input.graph
        fairness = input.fairness
        stateRanks = input.stateRanks
        actionRanks = input.actionRanks
        self.region = region
        starts = input.graph.initial
        triggers = (1..<region.via.count + 1).filter { state in region.via[state - 1] }
        best = Trace(path: [], loop: [], edges: [])
        // A fair group admits a closed walk through every member. With no restrictions,
        // starting on that walk beats every longer prefix, even with a longer loop.
        let home = unrestrictedStart ? groups.filter { members in members.contains(starts[0]) } : []
        oneMove = []
        if home.isEmpty {
            self.groups = groups
            // A fair walk one move away beats every more distant one. Keep every tie
            // and its whole group. Only the roots are restricted, never the loop rows.
            if unrestrictedStart && !groups.isEmpty {
                let source = starts[0]
                let next = Set((graph.offsets[source - 1]..<graph.offsets[source]).map { edge in graph.targets[edge] })
                let near = groups.filter { members in members.contains { state in next.contains(state) } }
                if !near.isEmpty {
                    self.groups = near
                    oneMove = next
                }
            }
            group = 0
            phase = .group
        } else {
            self.groups = home
            group = 1
            roots = starts
            required = Array(repeating: false, count: graph.count)
            beginRows()
        }
    }

    private mutating func beginRows() {
        offsets = [0]
        targets = []
        moves = []
        takes = []
        root = 0
        phase = .row
    }

    @Process private static func run() async throws {
        while true { try await advance() }
    }

    @Step private mutating func advance() throws {
        try #when(phase == .group || phase == .row || phase == .root || phase == .prefix)
        if phase == .group {
            if group == groups.count || starts.isEmpty || (!region.via.isEmpty && triggers.isEmpty) {
                phase = .idle
                outputs.answer(trace: best)
            } else {
                let members = groups[group]
                group += 1
                roots = (1..<graph.count + 1).filter { state in
                    members.contains(state) && (oneMove.isEmpty || oneMove.contains(state))
                }
                required = (1..<graph.count + 1).map { state in
                    !region.visit.isEmpty && members.contains(state) && region.visit[state - 1]
                }
                if region.visit.isEmpty || required.contains(true) {
                    beginRows()
                }
            }
        } else if phase == .row {
            addRow()
        } else if phase == .root {
            if root == roots.count {
                phase = .group
            } else {
                root += 1
                let cycleGraph = StateGraph(count: graph.count, offsets: offsets, targets: targets, initial: [])
                let promises = Fairness(strong: fairness.strong, takes: takes, enabled: fairness.enabled)
                cycles.find(graph: cycleGraph, ranks: moves.map { edge in actionRanks[edge] }, fairness: promises,
                            required: StateSet(members: required), root: roots[root - 1])
                phase = .cycle
            }
        } else {
            if start == starts.count {
                phase = .root
            } else {
                let target = triggers.isEmpty ? roots[root - 1] : triggers[trigger]
                paths.find(graph: graph, from: only(starts[start]), to: only(target),
                           within: StateSet(members: region.first), keeping: Array(repeating: true, count: graph.targets.count))
                phase = .first
            }
        }
    }

    private mutating func addRow() {
        let state = offsets.count
        let members = groups[group - 1]
        if members.contains(state) {
            let width = fairness.strong.count
            let row = (graph.offsets[state - 1]..<graph.offsets[state]).filter { edge in
                members.contains(graph.targets[edge]) && region.allowed[edge]
            }
            targets.append(contentsOf: row.map { edge in graph.targets[edge] })
            moves.append(contentsOf: row.map { edge in edge + 1 })
            takes.append(contentsOf: (0..<row.count * width).map { bit in
                fairness.takes[row[bit / width] * width + bit % width]
            })
            if region.stutter[state - 1] {
                targets.append(state)
                moves.append(0)
                takes.append(contentsOf: Array(repeating: false, count: width))
            }
        }
        offsets.append(targets.count)
        if state == graph.count { phase = .root }
    }

    @Outputs(of: \Self.cycles)
    private mutating func answered(_ output: FairCycleSearch.Output) {
        switch output {
        case .answer(let found, let cycle, let cycleEdges):
            if found {
                loop = Array(cycle.dropFirst())
                loopMoves = cycleEdges.map { edge in moves[edge - 1] }
                start = 0
                trigger = 0
                phase = .prefix
            } else {
                // Each selected root in the nearest fair layer admits a fair walk.
                assert(oneMove.isEmpty && (!unrestrictedStart || roots[root - 1] != starts[0]))
                phase = .root
            }
        }
    }

    func only(_ state: Int) -> StateSet {
        StateSet(members: (1..<graph.count + 1).map { node in state == node })
    }

    private mutating func nextPrefix() {
        trigger += 1
        if trigger >= triggers.count {
            start += 1
            trigger = 0
        }
        phase = .prefix
    }

    @Outputs(of: \Self.paths)
    private mutating func received(_ output: PathSearch.Output) {
        switch output {
        case .reached: break
        case .unreachable: nextPrefix()
        case .path(let trace):
            if phase == .first && !triggers.isEmpty {
                first = trace
                paths.find(graph: graph, from: only(triggers[trigger]), to: only(roots[root - 1]),
                           within: StateSet(members: region.second), keeping: Array(repeating: true, count: graph.targets.count))
                phase = .second
            } else {
                let path = phase == .first ? trace.path : first.path + Array(trace.path.dropFirst())
                let edges = phase == .first ? trace.edges : first.edges + trace.edges
                let candidate = Trace(path: path, loop: loop, edges: edges + loopMoves)
                if TemporalOrder.prefers(candidate, over: best, states: stateRanks, actions: actionRanks) {
                    best = candidate
                }
                nextPrefix()
            }
        }
    }

    @Invariant var witnessCloses: Bool {
        best.path.isEmpty || (!best.loop.isEmpty && best.path.count + best.loop.count == best.edges.count + 1
            && best.loop[best.loop.count - 1] == best.path[best.path.count - 1] && starts.contains(best.path[0]))
    }

    @Temporal var answers: TemporalProperty { .leadsTo(phase != .idle, phase == .idle) }
}
