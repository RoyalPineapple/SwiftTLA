import Foundation
import SwiftTLA

package enum GraphDifference: Equatable, Sendable {
    case observableNames(
        tlcVariables: Set<String>,
        swiftVariables: Set<String>,
        tlcActions: Set<String>,
        swiftActions: Set<String>
    )
    case initialStates(tlc: Set<CanonicalStateKey>, swift: Set<CanonicalStateKey>)
    case states(tlc: Set<CanonicalStateKey>, swift: Set<CanonicalStateKey>)
    case edges(tlc: Set<CanonicalEdge>, swift: Set<CanonicalEdge>)
    case viewProjection(tlc: Bool, swift: Bool)
    case completion(tlc: Bool, swift: Bool)
    case outcome(tlc: GraphRunOutcome, swift: GraphRunOutcome)
}

package struct GraphComparison: Equatable, Sendable {
    package let differences: [GraphDifference]

    package init(differences: [GraphDifference]) {
        self.differences = differences
    }

    package var matches: Bool { differences.isEmpty }
}

package func compareFiniteGraphs(
    tlc: GraphRun,
    swift: GraphRun
) -> GraphComparison {
    guard !tlc.usesView, !swift.usesView else {
        return GraphComparison(differences: [.viewProjection(tlc: tlc.usesView, swift: swift.usesView)])
    }
    var differences: [GraphDifference] = []
    if (tlc.graph.variableNames == swift.graph.variableNames) == false
        || (tlc.observableActions == swift.observableActions) == false {
        differences.append(
            .observableNames(
                tlcVariables: tlc.graph.variableNames,
                swiftVariables: swift.graph.variableNames,
                tlcActions: tlc.observableActions,
                swiftActions: swift.observableActions
            )
        )
    }
    if (tlc.graph.initialStateKeys == swift.graph.initialStateKeys) == false {
        differences.append(.initialStates(tlc: tlc.graph.initialStateKeys, swift: swift.graph.initialStateKeys))
    }
    if tlc.graph.sortedStateKeys != swift.graph.sortedStateKeys {
        differences.append(.states(tlc: Set(tlc.graph.states.keys), swift: Set(swift.graph.states.keys)))
    }
    if !tlc.graph.hasSameEdges(as: swift.graph) {
        differences.append(.edges(tlc: tlc.graph.edges, swift: swift.graph.edges))
    }
    if !tlc.isComplete || !swift.isComplete {
        differences.append(.completion(tlc: tlc.isComplete, swift: swift.isComplete))
    }
    if (tlc.outcome == swift.outcome) == false
        || !tlc.outcome.isConclusive || !swift.outcome.isConclusive {
        differences.append(.outcome(tlc: tlc.outcome, swift: swift.outcome))
    }
    return GraphComparison(differences: differences)
}

package func graphMismatchTraces(tlc: GraphRun, swift: GraphRun) throws -> [GraphTrace] {
    guard !tlc.usesView, !swift.usesView else {
        throw EvidenceFormatError.invalidField(record: "graph comparison", field: "concrete graphs for mismatch traces")
    }
    guard tlc.isComparable, swift.isComparable else {
        throw EvidenceFormatError.invalidField(record: "graph comparison", field: "complete graphs")
    }
    return try [("tlc-mismatch", tlc.graph, swift.graph), ("swift-mismatch", swift.graph, tlc.graph)].compactMap { id, graph, other in
        let initial = graph.initialStateKeys.subtracting(other.initialStateKeys).min()
        let edge = initial == nil ? graph.edges.subtracting(other.edges).min() : nil
        guard let target = initial ?? edge?.source ?? Set(graph.states.keys).subtracting(other.states.keys).min() else {
            return nil
        }
        var steps = try graphPath(to: target, in: graph)
        if let edge { steps.append(.init(state: edge.target, action: edge.action)) }
        let trace = GraphTrace(id: id, steps: steps)
        try trace.validate(in: graph)
        return trace
    }
}

/// The shortest path from an initial state to `target`: initial states in key order, the edges of each
/// state in edge order, and the first way found to each state. The search is the `ShortestTraceSearch`
/// machine (`shortestTrace`), over states numbered in key order.
func graphPath(to target: CanonicalStateKey, in graph: CanonicalGraph) throws -> [GraphTraceStep] {
    let keys = graph.sortedStateKeys
    let number = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, $0) })
    let outgoing = Dictionary(grouping: graph.edges.sorted(), by: \.source)
    let edges = keys.flatMap { outgoing[$0] ?? [] }
    let offsets = keys.reduce(into: [0]) { $0.append($0[$0.count - 1] + (outgoing[$1]?.count ?? 0)) }
    // A graph names only its own states in its initial states and edges.
    let targets = edges.compactMap { number[$0.target] }
    let initial = graph.initialStateKeys.sorted().compactMap { number[$0] }
    guard let goal = number[target], targets.count == edges.count, initial.count == graph.initialStateKeys.count,
          let found = try shortestTrace(offsets: offsets, targets: targets, initial: initial, goal: goal) else {
        throw EvidenceFormatError.invalidField(record: target.canonicalEncoding, field: "reachable mismatch state")
    }
    return [GraphTraceStep(state: keys[found.start], action: nil)]
        + found.edges.map { GraphTraceStep(state: edges[$0].target, action: edges[$0].action) }
}
