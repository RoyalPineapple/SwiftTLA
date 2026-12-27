@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAEngineModels

enum FairnessGraphAction: String, CaseIterable, Hashable, Sendable {
    case progress, motion
}

typealias FairnessGraphRule = (scope: FairnessGraphAction, isStrong: Bool)

enum FairnessGraphClaim: CaseIterable, Equatable {
    case eventually, alwaysEventually, eventuallyAlways

    func condition(hits: Set<Int>) -> TemporalCondition<@Sendable (Int, Int) throws -> Bool> {
        let predicate: @Sendable (Int, Int) throws -> Bool = { state, _ in hits.contains(state) }
        switch self {
        case .eventually: return .eventually(predicate)
        case .alwaysEventually: return .alwaysEventually(predicate)
        case .eventuallyAlways: return .eventuallyAlways(predicate)
        }
    }
}

struct FairnessTestGraph {
    struct Edge {
        let action: FairnessGraphAction
        let target: Int
    }

    let rows: [[Edge]]

    var vertices: Set<Int> { Set(rows.indices) }

    static func twoVertices(edgeMask: Int) -> Self {
        let pair = 0..<2
        let candidates = pair.flatMap { target in FairnessGraphAction.allCases.map { Edge(action: $0, target: target) } }
        return Self(rows: pair.map { source in
            candidates.enumerated().compactMap { position, edge in
                edgeMask & (1 << (source * candidates.count + position)) == 0 ? nil : edge
            }
        })
    }

    static func intermittentProgress(explicitStutters: Bool) -> Self {
        var rows: [[Edge]] = [
            [.init(action: .progress, target: 2), .init(action: .motion, target: 1)],
            [.init(action: .motion, target: 0)], []
        ]
        if explicitStutters {
            rows[0].append(.init(action: .progress, target: 0))
            rows[1].append(.init(action: .progress, target: 1))
        }
        return Self(rows: rows)
    }

    func isEnabled(_ action: FairnessGraphAction, at source: Int) -> Bool {
        rows[source].contains { $0.action == action && $0.target != source }
    }

    func initialMachine(at start: Int) throws -> EdgeListWalk.Machine {
        let numbered = SearchGraph(successors: rows.map { $0.map(\.target) }, initial: [start])
        let search = numbered.configuration(goal: nil)
        return try EdgeListWalk.Machine.makeMachine(.init(node: start + 1), configuration: .init(
            stateCount: rows.count, offsets: search.offsets, targets: search.targets))
    }

    func checker(fairness: [FairnessGraphRule], admittedEnabledness: [FairnessGraphAction: Set<Int>]? = nil)
        -> TemporalGraphAdapter<Int, FairnessGraphAction, FairnessGraphAction> {
        let transitions = Dictionary(uniqueKeysWithValues: rows.enumerated().map { source, edges in
            (source, edges.map { GraphEdge(source: source, action: $0.action, target: $0.target) })
        })
        return TemporalGraphAdapter(states: vertices, transitions: transitions, fairness: fairness,
            matches: { $0 == $1 }, actionOrder: { $0.rawValue < $1.rawValue }, stateOrder: { $0 < $1 },
            enabledness: admittedEnabledness.map { scopes in
                scopes.mapValues { enabled in Dictionary(uniqueKeysWithValues: rows.indices.map { ($0, enabled.contains($0)) }) }
            })
    }

    /// Reference reachability by repeated edge relaxation on the independent edge rows.
    private func reaches(from start: Int, within allowed: Set<Int>) -> Set<Int> {
        guard allowed.contains(start) else { return [] }
        var reached: Set = [start]
        for _ in rows.indices {
            let next = reached.flatMap { rows[$0].map(\.target).filter(allowed.contains) }
            reached.formUnion(next)
        }
        return reached
    }

    /// At most fifteen possible nonempty recurrent supports, regardless of walk length.
    /// Within a mutually reachable support, paths can join every fairness-required edge and
    /// predicate-required vertex into one closed walk. A singleton can always repeat its implicit
    /// stutter, provided it has no outstanding fairness obligation.
    func admitsViolation(
        of claim: FairnessGraphClaim, hits: Set<Int>, start: Int, fairness: [FairnessGraphRule],
        admittedEnabledness: [FairnessGraphAction: Set<Int>]?
    ) -> Bool {
        precondition((1...4).contains(rows.count))
        let misses = vertices.subtracting(hits)
        let reachable = reaches(from: start, within: claim == .eventually ? misses : vertices)
        for mask in 1..<(1 << rows.count) {
            let support = Set(rows.indices.filter { mask & (1 << $0) != 0 })
            guard !support.isDisjoint(with: reachable) else { continue }
            if claim == .eventuallyAlways {
                guard !support.isDisjoint(with: misses) else { continue }
            } else {
                guard support.isSubset(of: misses) else { continue }
            }
            guard support.allSatisfy({ reaches(from: $0, within: support) == support }) else { continue }
            let fair = fairness.allSatisfy { rule in
                let active = support.filter {
                    admittedEnabledness?[rule.scope]?.contains($0) ?? isEnabled(rule.scope, at: $0)
                }
                let obligation = rule.isStrong ? !active.isEmpty : active.count == support.count
                return !obligation || support.contains { source in
                    rows[source].contains { $0.action == rule.scope && $0.target != source && support.contains($0.target) }
                }
            }
            if fair { return true }
        }
        return false
    }
}
