@testable import SwiftTLA

/// A seed is a case number. Use raw SplitMix64 draws so the standard library's
/// sampling algorithms and the randomized iteration order of sets cannot affect the inputs.
struct TemporalJudgeDifferentialGraph: Encodable, Sendable {
    typealias Judge = TemporalGraphAdapter<Int, Int, Int>
    typealias Predicate = @Sendable (Int, Int) throws -> Bool

    struct Edge: Encodable {
        let action: Int
        let target: Int
    }

    struct Promise: Encodable {
        let scope: Int
        let strong: Bool
    }

    let seed: Int
    let rows: [[Edge]]
    let roots: [Int]
    let fairness: [Promise]
    let enabledness: [Int: [Int: Bool]]?
    let descendingActions: Bool
    let descendingStates: Bool
    let trigger: Int
    let goal: Int
    let permitted: Int
    let abstractEnabled: Int
    let abstractTaken: Int

    init(seed: Int) {
        self.seed = seed
        var random = SeededGenerator(state: UInt64(seed))
        func draw(_ bound: Int) -> Int { Int(random.next() % UInt64(bound)) }
        let count = 1 + draw(5)
        let vertices = 0..<count
        rows = vertices.map { _ in
            (0..<draw(5)).map { _ in Edge(action: 1 + draw(3), target: draw(count)) }
        }
        let starts = vertices.filter { _ in draw(2) == 1 }
        roots = starts.isEmpty ? [draw(count)] : starts.reversed().map { $0 }
        // Scope 4 groups all actions. Scope 2 counts a named self-loop as a move.
        let promises = (0..<draw(4)).map { _ in Promise(scope: 1 + draw(4), strong: draw(2) == 1) }
        fairness = promises
        var probes: [Int: [Int: Bool]] = [:]
        if draw(4) == 0 {
            for scope in Set(promises.map(\.scope)).sorted() {
                probes[scope] = Dictionary(uniqueKeysWithValues: vertices.map { ($0, draw(2) == 1) })
            }
            enabledness = probes
        } else {
            enabledness = nil
        }
        descendingActions = draw(2) == 1
        descendingStates = draw(2) == 1
        trigger = draw(1 << count)
        goal = draw(1 << count)
        permitted = draw(1 << (count * count))
        abstractEnabled = draw(1 << count)
        abstractTaken = draw(1 << (count * count))
    }

    func judge() -> Judge {
        let transitions = Dictionary(uniqueKeysWithValues: rows.enumerated().map { source, edges in
            (source, edges.map { GraphEdge(source: source, action: $0.action, target: $0.target) })
        })
        return Judge(states: Set(rows.indices), transitions: transitions,
            fairness: fairness.map { ($0.scope, $0.strong) },
            matches: { action, scope in scope == 4 || action == scope },
            changes: { before, after, scope in scope == 2 || before != after },
            actionOrder: { descendingActions ? $0 > $1 : $0 < $1 },
            stateOrder: { descendingStates ? $0 > $1 : $0 < $1 },
            enabledness: enabledness)
    }

    /// The order here is also the order of analyses in each JSON line.
    func analyses(_ judge: Judge) throws -> [TemporalAnalysis<Int, Int?>] {
        let source: Predicate = { state, _ in trigger & (1 << state) != 0 }
        let target: Predicate = { state, _ in goal & (1 << state) != 0 }
        let step: Predicate = { before, after in permitted & (1 << (before * rows.count + after)) != 0 }
        let claims: [TemporalCondition<Predicate>] = [
            .always(step), .eventually(target), .alwaysEventually(target), .eventuallyAlways(target),
            .leadsTo(source, target), .eventuallyIfEver(source, target),
            .all([]), .all([.always(step), .eventually(target), .leadsTo(source, target)]),
            .conditional(source, then: .all([.alwaysEventually(target), .always(step)]), else: .eventuallyAlways(target))
        ]
        var results = try claims.map { try judge.analyze($0, initialStates: roots, renderScope: String.init) }
        results.append(try judge.analyze(.always(step), initialStates: roots, checkSafetyPrefixes: true,
            fairnessAvailable: false, renderScope: String.init))
        results.append(try judge.analyze(.all([.eventually(target), .always(step)]), initialStates: roots,
            checkSafetyPrefixes: true, fairnessAvailable: false, renderScope: String.init))
        return results
    }

    func violation(_ judge: Judge, strong: Bool) throws -> FairLassoWitness<Int, Int?>? {
        let enabled = Set(rows.indices.filter { abstractEnabled & (1 << $0) != 0 })
        return try judge.fairnessViolation(initialStates: roots, isStrong: strong,
            enabledStates: enabled, takesAction: { before, after in
                before != after && abstractTaken & (1 << (before * rows.count + after)) != 0
            })
    }
}

/// Preserve diagnostic order and action positions, including nil stutters.
/// Only unordered collections need canonicalization for byte comparison.
struct TemporalJudgeDifferentialRecord: Encodable {
    struct Trace: Encodable {
        let prefix: [Int]
        let prefixActions: [Int?]
        let cycle: [Int]
        let cycleActions: [Int?]

        init(_ witness: FairLassoWitness<Int, Int?>) {
            prefix = witness.prefix
            prefixActions = witness.prefixActions
            cycle = witness.cycle
            cycleActions = witness.cycleActions
        }
    }

    struct Safety: Encodable {
        let states: [Int]
        let actions: [Int?]
        let outside: Bool

        init(_ prefix: TemporalSafetyPrefix<Int, Int?>) {
            states = prefix.states
            actions = prefix.actions
            outside = prefix.isOutsideRetainedGraph
        }
    }

    struct Analysis: Encodable {
        let status: String
        let reason: String
        let witness: Trace?
        let safety: Safety?
        let enabledActions: [String: [Int: Bool]]
        let fairComponents: [[Int]]
        let rejectedComponents: [[Int]]
        let conjunct: Int?

        init(_ result: TemporalAnalysis<Int, Int?>) {
            status = String(describing: result.status)
            reason = result.reason.rawValue
            witness = result.witness.map(Trace.init)
            safety = result.safetyPrefix.map(Safety.init)
            enabledActions = result.enabledActions
            fairComponents = result.fairComponents.map { $0.sorted() }
            rejectedComponents = result.rejectedComponents.map { $0.sorted() }
            conjunct = result.conjunct
        }
    }

    let input: TemporalJudgeDifferentialGraph
    let hasFairBehavior: Bool
    let weakViolation: Trace?
    let strongViolation: Trace?
    let analyses: [Analysis]
}
