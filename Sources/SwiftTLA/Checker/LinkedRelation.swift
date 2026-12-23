/// A source index is local to one search and one role. Each edge stores the complete ordered
/// batch before any output is dropped, blocked, or passed through by an enclosing router.
struct LinkedInteraction: Hashable, Sendable {
    enum Move: Hashable, Sendable {
        case input(FormalActionCall)
        case inside(Int, FormalActionCall)
    }
    let role: String
    let copy: Int?
    let move: Move
    let outputs: [TransitionEffectObservation]
}

extension LinkedInteraction {
    /// A step of the member's own that sends nothing. The parent sees it only through what it changes in the
    /// member's observation, so a silent step between two states the parent observes alike can be left out.
    var isSilent: Bool {
        guard case .inside = move else { return false }
        return outputs.isEmpty
    }
}

struct LinkedObservation: Hashable, Sendable {
    var refused: Set<FormalActionCall>
    var failed: Set<Int>
    var reached: Set<Int>
    var idle: Bool
    var unfinished = false
    var queues: [[TransitionEffectObservation]] = []
}

struct LinkedGraph: Sendable {
    struct Edge: Hashable, Sendable {
        let label: LinkedInteraction
        let target: Int
    }
    struct Row: Sendable {
        var observation: LinkedObservation
        var edges: [Edge]
    }
    var starts: Set<Int>
    var rows: [Row]
    var complete: Bool

    /// Intern exact values in encounter order. The model owns all splitting and termination.
    /// Each round of refinement examines every row once, and each row it examines spends one unit of `budget`,
    /// the part of the check's state limit left. Only whole rounds are admitted.
    func partition(budget: Int) throws -> LinkedRelation {
        var observations: [LinkedObservation: Int] = [:]
        var labels: [LinkedInteraction: Int] = [:]
        var colors: [Int] = [], offsets = [0], codes: [Int] = [], targets: [Int] = []
        guard complete, !rows.isEmpty, !starts.isEmpty, starts.allSatisfy(rows.indices.contains) else {
            throw LinkedPlanError.incomplete
        }
        for (index, row) in rows.enumerated() {
            try LaneCancellation.check()
            if observations[row.observation] == nil { observations[row.observation] = index }
            colors.append(observations[row.observation] ?? index)
            for edge in row.edges {
                guard rows.indices.contains(edge.target) else { throw LinkedPlanError.incomplete }
                let code = labels[edge.label] ?? labels.count
                labels[edge.label] = code
                codes.append(code)
                targets.append(edge.target)
            }
            offsets.append(codes.count)
        }
        let configuration = try Self.configuration(observations: colors, offsets: offsets, labels: codes, targets: targets,
                                                   silent: rows.flatMap { $0.edges.map(\.label.isSilent) })
        var machine = try LinkedPartition.Machine.makeMachine(configuration: configuration)
        // A round is one classify step per row and one finishRound step. The machine runs one round at a time, so a
        // failure knows how many rows were examined: every row of each finished round and `next` of the current one.
        let round = 2 * rows.count + 1
        precondition(configuration.stepBound % round == 0, "The partition's step bound is not a whole number of rounds.")
        let limit = min(max(budget, 0) / rows.count * round, configuration.stepBound)
        var steps = 0
        do {
            while true {
                let chunk = min(round, limit - steps)
                do {
                    steps += try machine.runToCompletion(maximumSteps: chunk)
                    break
                } catch RunToCompletionError.stepLimitExceeded {
                    steps += chunk
                    if steps < limit { continue }
                    if limit < configuration.stepBound { throw LinkedPlanError.budget }
                    throw LinkedRefinementFailure(examined: steps / round * rows.count,
                        reason: RunToCompletionError.stepLimitExceeded(limit: limit, location: machine.state.pc.rawValue))
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error where !(error is LinkedPlanError || error is LinkedRefinementFailure) {
            throw LinkedRefinementFailure(examined: steps / round * rows.count + machine.state.next.count, reason: error)
        }
        let result = machine.state
        var classes: [Int: Int] = [:]
        let mapping = result.blocks.map { block in
            if let number = classes[block] { return number }
            let number = classes.count
            classes[block] = number
            return number
        }
        return try LinkedRelation(rows: rows, mapping: mapping, starts: starts, examined: steps / round * rows.count)
    }

    /// Order the states so that each silent step's target comes before its source. If the silent steps that move
    /// form a cycle, a member could step silently forever, so no step is treated as silent: strong bisimulation.
    private static func configuration(observations: [Int], offsets: [Int], labels: [Int], targets: [Int],
                                      silent: [Bool]) throws -> LinkedPartition.Configuration {
        let count = observations.count
        let successors = (0..<count).map { state in
            (offsets[state]..<offsets[state + 1]).filter { silent[$0] && targets[$0] != state }.map { targets[$0] + 1 }
        }
        guard silent.contains(true) else {
            return .init(observations: observations, offsets: offsets, labels: labels, targets: targets)
        }
        let search = try PostOrderClosure.run(.init(successors: successors, roots: Array(1...count)))
        guard search.cycle.isEmpty, search.order.count == count else {
            return .init(observations: observations, offsets: offsets, labels: labels, targets: targets)
        }
        let order = search.order.map { $0 - 1 }
        var rank = [Int](repeating: 0, count: count)
        for (position, state) in order.enumerated() { rank[state] = position }
        return .init(observations: observations, offsets: offsets, labels: labels, targets: targets,
                     silent: silent, order: order, rank: rank)
    }
}

/// Refinement that examined `examined` rows and then failed for `reason`, which is not the check's limit.
struct LinkedRefinementFailure: Error, CustomStringConvertible {
    let examined: Int
    let reason: any Error

    var description: String { String(describing: reason) }
}

enum LinkedPlanError: Error, CustomStringConvertible {
    case incomplete
    case unsupported
    case invalid
    case outsideDomain
    case replay
    /// Refinement would examine more rows than the check's state limit leaves.
    case budget

    var description: String {
        switch self {
        case .incomplete: "incomplete"
        case .unsupported: "unsupported"
        case .invalid: "invalid"
        case .outsideDomain: "outsideDomain"
        case .replay: "replay"
        case .budget: "state limit reached during refinement"
        }
    }
}

struct LinkedRelation: Sendable {
    var mapping: [Int]
    /// The concrete state that stands for each class: one with no silent step inside its class.
    var witnesses: [Int]
    /// Whether some state takes a silent step inside its class, so that only its witness shows every step of the class.
    var hidesSteps = false
    var starts: Set<Int>
    var rows: [LinkedGraph.Row]
    /// Rows refinement examined to build this relation, one unit of the check's state limit each.
    var examined = 0

    /// For each class, the first state that takes no silent step to another state of its class, so it shows every step
    /// of the class directly. A class whose states all step silently to one another came from strong bisimulation,
    /// where every state shows every step of its class: its first state stands for it.
    /// `hidesSteps`: some state steps silently to another state of its class, so it does not show every step of its
    /// class itself, and a search must take the class's steps from its witness.
    static func witnesses(mapping: [Int], silentTargets: (Int) -> [Int]) throws -> (witnesses: [Int], hidesSteps: Bool) {
        let count = Set(mapping).count
        guard Set(mapping) == Set(0..<count) else { throw LinkedPlanError.invalid }
        var first = [Int?](repeating: nil, count: count), settled = [Int?](repeating: nil, count: count)
        var hidesSteps = false
        for (index, block) in mapping.enumerated() {
            if first[block] == nil { first[block] = index }
            let steps = silentTargets(index).allSatisfy({ $0 == index || mapping[$0] != block })
            if !steps { hidesSteps = true }
            if settled[block] == nil && steps { settled[block] = index }
        }
        return (zip(settled, first).compactMap { $0 ?? $1 }, hidesSteps)
    }

    /// A relation with the class rows given, each class standing as its first state: a candidate for `defect` to
    /// judge, written without the splitter.
    init(mapping: [Int], starts: Set<Int>, rows: [LinkedGraph.Row]) {
        self.mapping = mapping
        self.starts = starts
        self.rows = rows
        witnesses = rows.indices.map { block in mapping.firstIndex(of: block) ?? -1 }
    }

    /// The relation of `mapping` over `concrete`, each class standing as its witness's row: the first state of the
    /// class that takes no silent step to another state of its class, so it shows every step of the class directly.
    init(rows concrete: [LinkedGraph.Row], mapping: [Int], starts: Set<Int>, examined: Int = 0) throws {
        let (chosen, hidesSteps) = try Self.witnesses(mapping: mapping) { index in
            concrete[index].edges.filter(\.label.isSilent).map(\.target)
        }
        self.hidesSteps = hidesSteps
        self.mapping = mapping
        self.witnesses = chosen
        self.starts = Set(starts.map { mapping[$0] })
        self.examined = examined
        rows = chosen.map { witness in
            var row = concrete[witness]
            var seen: Set<LinkedGraph.Edge> = []
            row.edges = row.edges.map { LinkedGraph.Edge(label: $0.label, target: mapping[$0.target]) }
                .filter { seen.insert($0).inserted }
            return row
        }
    }

    enum Defect: Equatable {
        case scope
        case observation(Int)
        case missing(Int, LinkedGraph.Edge)
        case invented(Int, LinkedGraph.Edge)
    }

    /// Check the two simulation directions directly against every concrete row. This does
    /// not trust the splitter, its numbering, the choice of a witness, or even maximality.
    /// A silent step that stays in its class needs no partner. Every other step of a state is a step of its class,
    /// and the state can take every step of its class, after silent steps that stay in the class: branching
    /// bisimulation, which is strong bisimulation when no step is silent.
    func defect(in graph: LinkedGraph) -> Defect? {
        guard graph.complete, !graph.starts.isEmpty, graph.starts.allSatisfy(graph.rows.indices.contains),
              mapping.count == graph.rows.count, Set(mapping) == Set(rows.indices),
              mapping.allSatisfy(rows.indices.contains), witnesses.count == rows.count,
              witnesses.enumerated().allSatisfy({ graph.rows.indices.contains($1) && mapping[$1] == $0 }),
              starts == Set(graph.starts.map({ mapping[$0] })) else { return .scope }
        // Silent steps that move and form a cycle could repeat forever: then no step is skipped (strong
        // bisimulation). Otherwise a silent step to another state of its class may be skipped; one that stays where
        // it is can repeat forever, so it is a step of its own.
        let branching = !Self.silentCycle(in: graph)
        func inert(_ edge: LinkedGraph.Edge, from source: Int) -> Bool {
            branching && edge.label.isSilent && edge.target != source && mapping[edge.target] == mapping[source]
        }
        for (source, original) in graph.rows.enumerated() {
            let candidate = rows[mapping[source]]
            guard original.observation == candidate.observation else { return .observation(source) }
            let candidateEdges = Set(candidate.edges)
            for edge in original.edges where !inert(edge, from: source) {
                guard mapping.indices.contains(edge.target),
                      candidateEdges.contains(.init(label: edge.label, target: mapping[edge.target])) else {
                    return .missing(source, edge)
                }
            }
            // Every step of the class, from this state or a state it reaches by silent steps inside the class.
            var reached: Set<LinkedGraph.Edge> = [], seen: Set<Int> = [source], frontier = [source]
            while let state = frontier.popLast() {
                for edge in graph.rows[state].edges {
                    guard mapping.indices.contains(edge.target) else { return .missing(state, edge) }
                    if inert(edge, from: state) {
                        if seen.insert(edge.target).inserted { frontier.append(edge.target) }
                    } else {
                        reached.insert(.init(label: edge.label, target: mapping[edge.target]))
                    }
                }
            }
            if let edge = candidate.edges.first(where: { !reached.contains($0) }) { return .invented(source, edge) }
        }
        return nil
    }

    /// Whether silent steps between different states form a cycle, found without the partition's own ordering.
    static func silentCycle(in graph: LinkedGraph) -> Bool {
        // 0 unvisited, 1 on the current path, 2 done.
        var color = [Int](repeating: 0, count: graph.rows.count)
        for root in graph.rows.indices where color[root] == 0 {
            var stack: [(state: Int, next: Int)] = [(root, 0)]
            color[root] = 1
            while let (state, next) = stack.last {
                let edges = graph.rows[state].edges
                guard next < edges.count else {
                    color[state] = 2
                    stack.removeLast()
                    continue
                }
                stack[stack.count - 1].next += 1
                let edge = edges[next]
                guard edge.label.isSilent, edge.target != state, graph.rows.indices.contains(edge.target) else { continue }
                if color[edge.target] == 1 { return true }
                if color[edge.target] == 0 {
                    color[edge.target] = 1
                    stack.append((edge.target, 0))
                }
            }
        }
        return false
    }
}

package struct LinkedProjectionFailure: Error {
    package let admitted: Int
}
