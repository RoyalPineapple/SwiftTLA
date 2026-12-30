/// A source index is local to one search and one role. Each edge stores the complete ordered
/// batch before a holder filters and routes its publications.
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
        let configuration = LinkedPartition.Configuration(observations: colors, offsets: offsets, labels: codes, targets: targets)
        var machine = try LinkedPartition.makeMachine(configuration: configuration)
        // A round is one classify step per row and one finishRound step. The machine runs one round at a time, so a
        // failure knows how many rows were examined: every row of each finished round and `next` of the current one.
        let round = rows.count + 1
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
                        reason: RunToCompletionError.stepLimitExceeded(limit: limit, location: machine.pc.rawValue))
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error where !(error is LinkedPlanError || error is LinkedRefinementFailure) {
            throw LinkedRefinementFailure(examined: steps / round * rows.count + machine.next.count, reason: error)
        }
        let result = machine
        var classes: [Int: Int] = [:], witnesses: [Int] = []
        let mapping = result.blocks.enumerated().map { index, block in
            if let number = classes[block] { return number }
            let number = witnesses.count
            classes[block] = number
            witnesses.append(index)
            return number
        }
        let quotient = witnesses.map { witness in
            var row = rows[witness]
            var seen: Set<Edge> = []
            row.edges = row.edges.map { Edge(label: $0.label, target: mapping[$0.target]) }
                .filter { seen.insert($0).inserted }
            return row
        }
        return LinkedRelation(mapping: mapping, starts: Set(starts.map { mapping[$0] }), rows: quotient,
                              examined: steps / round * rows.count)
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
    case missingDependency(String)
    case invalid
    case outsideDomain
    case replay
    /// Refinement would examine more rows than the check's state limit leaves.
    case budget

    var description: String {
        switch self {
        case .incomplete: "incomplete"
        case .unsupported: "unsupported"
        case .missingDependency(let reason): reason
        case .invalid: "invalid"
        case .outsideDomain: "outsideDomain"
        case .replay: "replay"
        case .budget: "state limit reached during refinement"
        }
    }
}

struct LinkedRelation: Sendable {
    var mapping: [Int]
    var starts: Set<Int>
    var rows: [LinkedGraph.Row]
    /// Rows refinement examined to build this relation, one unit of the check's state limit each.
    var examined = 0

    enum Defect: Equatable {
        case scope
        case observation(Int)
        case missing(Int, LinkedGraph.Edge)
        case invented(Int, LinkedGraph.Edge)
    }

    /// Check the two simulation directions directly against every concrete row. This does
    /// not trust the splitter, its numbering, the choice of a witness, or even maximality.
    func defect(in graph: LinkedGraph) -> Defect? {
        guard graph.complete, !graph.starts.isEmpty, graph.starts.allSatisfy(graph.rows.indices.contains),
              mapping.count == graph.rows.count, Set(mapping) == Set(rows.indices),
              starts == Set(graph.starts.map({ mapping[$0] })) else { return .scope }
        for (source, original) in graph.rows.enumerated() {
            let candidate = rows[mapping[source]]
            guard original.observation == candidate.observation else { return .observation(source) }
            if original.edges.count == 1, candidate.edges.count == 1 {
                let edge = original.edges[0]
                guard mapping.indices.contains(edge.target),
                      candidate.edges[0] == LinkedGraph.Edge(label: edge.label, target: mapping[edge.target]) else {
                    return .missing(source, edge)
                }
                continue
            }
            let candidateEdges = Set(candidate.edges)
            var projected: Set<LinkedGraph.Edge> = []
            for edge in original.edges {
                guard mapping.indices.contains(edge.target) else { return .missing(source, edge) }
                let projectedEdge = LinkedGraph.Edge(label: edge.label, target: mapping[edge.target])
                guard candidateEdges.contains(projectedEdge) else { return .missing(source, edge) }
                projected.insert(projectedEdge)
            }
            for edge in candidate.edges {
                guard projected.contains(edge) else { return .invented(source, edge) }
            }
        }
        return nil
    }
}

package struct LinkedProjectionFailure: Error {
    package let admitted: Int
}
