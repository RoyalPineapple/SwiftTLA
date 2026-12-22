import SwiftTLA
import SwiftTLAMacros

/// Check whether a strongly connected component contains a fair repeating behavior. If a strong fairness condition blocks it, identify the smaller graph to search next.
///
/// ## The graph supplied by the caller
///
/// The liveness checker looks for an infinite behavior by searching for a reachable cycle. A strongly connected component is a set of vertices in which every vertex can reach every other. The caller supplies one such component from `StronglyConnectedComponents`. This assumption makes it possible to construct a closed walk through every node and edge in the component.
///
/// The nodes have IDs starting at 1 in state order. Only internal edges are included. Outgoing edges of node `n` occupy `offsets[n - 1]..<offsets[n]` in the Swift array `targets`. An edge ID starts at 1.
///
/// Fairness conditions are in the caller's order. `strong[c]` says condition index `c` is strong. The flat array `takes[(e - 1) * conditionCount + c]` records whether edge `e` takes the action covered by the condition. `enabled[(n - 1) * conditionCount + c]` records whether that action is enabled in node `n`. The condition index `c` starts at zero.
///
/// ## What fairness requires
///
/// An infinite behavior that repeats a closed walk satisfies weak fairness for an action if the walk takes the action or visits some state where it is disabled. Weak fairness requires an action that stays enabled to eventually run. Strong fairness requires an action that becomes enabled repeatedly to eventually run. The repeating walk must take that action or visit only states where it is disabled.
///
/// Because the input is strongly connected, a walk can visit every supplied edge and node and return to its start. The witnesses above therefore determine whether a walk through the component can be fair. The model checks these witnesses using the given graph and enabledness data.
///
/// ## How the verdict is chosen
///
/// The process makes two decisions. `findFailingStrong` looks for the first strong fairness condition, in caller order, that does not hold. If there is one, any fair walk that avoids taking its action must avoid every state where its action is enabled. `reduce` then produces `.reducible`, with that condition in `failing` and the disabled states in `remaining`. The caller computes strongly connected components again on this smaller set.
///
/// When every strong condition holds, `judge` looks for the first condition that does not hold. It is weak and produces `.unfair`: its action has no internal taking edge and is enabled in every node. If every condition holds, the verdict is `.fair`.
///
/// The invariants check the selected condition, the witnesses for a fair verdict, the blocking weak condition for an unfair verdict, and the precise reduced set for a reducible verdict. The reduction must shrink the component. `terminates` checks that the run finishes: the process is weakly fair, and it takes at most two steps.
///
/// The steps of `LivenessChecker.fairComponents` and `isFair` (LivenessChecker.swift) for one component, and where each
/// one is here:
///
/// | Statement of `fairComponents` / `isFair`                                | Here |
/// |-------------------------------------------------------------------------|------|
/// | `fairness.compactMap { $0.isStrong ... isFair(...) ? nil : $0.scope }.first` | `findFailingStrong`: `firstFailingStrong(from: 1)` |
/// | `let reduced = component.filter { enabled[action]?[$0] != true }`        | `reduce`: `remaining` |
/// | `fairness.contains(where: { !isFair($0, ...) })`                         | `judge`: `firstFailing(from: 1)` |
/// | `let taken = component.contains { ... matches(edge, scope) && component.contains(edge.target) }` | `holds`: `taken` |
/// | `condition.isStrong ? enabledStates.isEmpty : enabledStates.count < component.count` | `holds`: `enabledNowhere`, `disabledSomewhere` |
@TLAModel
package struct FairComponentVerdict {
    package enum Verdict: String, CaseIterable, Sendable {
        case undecided, fair, reducible, unfair
    }

    package let nodeCount: Int
    package let offsets: [Int]
    package let targets: [Int]
    package let conditionCount: Int
    package let strong: [Bool]
    package let takes: [Bool]
    package let enabled: [Bool]

    /// The last condition looked at, zero before the first: the failing strong one, the failing weak one of an
    /// unfair verdict, or the last condition.
    private(set) package var condition: Int = 0
    /// The first strong condition that does not hold, zero while there is none.
    private(set) package var failing: Int = 0
    /// The nodes where the failing condition's action is not enabled.
    private(set) package var remaining: Set<Int> = []
    private(set) package var verdict: Verdict = .undecided

    init(nodeCount: Int, offsets: [Int], targets: [Int], conditionCount: Int, strong: [Bool], takes: [Bool],
         enabled: [Bool]) {
        self.nodeCount = nodeCount
        self.offsets = offsets
        self.targets = targets
        self.conditionCount = conditionCount
        self.strong = strong
        self.takes = takes
        self.enabled = enabled
    }

    @Assumption var validConfiguration: Bool {
        let hasOffsetShape = nodeCount >= 1 && offsets.count == nodeCount + 1
            && offsets[0] == 0 && offsets[nodeCount] == targets.count
        let hasOrderedOffsets = hasOffsetShape && (0..<nodeCount).allSatisfy { number in
            offsets[number] <= offsets[number + 1]
        }
        let hasValidTargets = hasOrderedOffsets && (0..<targets.count).allSatisfy { target in
            targets[target] >= 1 && targets[target] <= nodeCount
        }
        return hasValidTargets && conditionCount >= 0 && strong.count == conditionCount
            && takes.count == targets.count * conditionCount && enabled.count == nodeCount * conditionCount
    }

    /// Whether some edge inside the component takes condition `number`'s action.
    func taken(_ number: Int) -> Bool {
        (0..<targets.count).contains { edge in takes[edge * conditionCount + number - 1] }
    }

    /// Whether condition `number`'s action is enabled in node `place`.
    func enables(_ number: Int, at place: Int) -> Bool {
        enabled[(place - 1) * conditionCount + number - 1]
    }

    /// Whether condition `number` holds in the component.
    func holds(_ number: Int) -> Bool {
        let enabledNowhere = (1..<nodeCount + 1).allSatisfy { place in !enables(number, at: place) }
        let disabledSomewhere = (1..<nodeCount + 1).contains { place in !enables(number, at: place) }
        return taken(number) || (strong[number - 1] ? enabledNowhere : disabledSomewhere)
    }

    /// The first strong condition from `number` on that does not hold, or `conditionCount + 1`.
    func firstFailingStrong(from number: Int) -> Int {
        number == conditionCount + 1 || (strong[number - 1] && !holds(number)) ? number
            : firstFailingStrong(from: number + 1)
    }

    /// The first condition from `number` on that does not hold, or `conditionCount + 1`.
    func firstFailing(from number: Int) -> Int {
        number == conditionCount + 1 || !holds(number) ? number : firstFailing(from: number + 1)
    }

    /// A failing strong condition reduces the component; otherwise the conditions decide whether it is fair.
    @Process private static func run() async throws {
        if try await findFailingStrong() {
            try await reduce()
        } else {
            try await judge()
        }
    }

    /// Looks for the first strong condition that does not hold. Whether there is one: it is `failing`.
    @Step private mutating func findFailingStrong() -> Bool {
        let first = firstFailingStrong(from: 1)
        if first > conditionCount {
            condition = conditionCount
            return false
        }
        condition = first
        failing = first
        return true
    }

    /// Keeps the nodes where the failing condition's action is not enabled.
    @Step private mutating func reduce() {
        remaining = Set((1..<nodeCount + 1).filter { place in !enables(failing, at: place) })
        verdict = .reducible
    }

    /// With every strong condition holding: unfair at the first condition that does not hold, which is weak, and
    /// fair when every condition holds.
    @Step private mutating func judge() {
        let first = firstFailing(from: 1)
        if first > conditionCount {
            condition = conditionCount
            verdict = .fair
        } else {
            condition = first
            verdict = .unfair
        }
    }

    // The conditions before the one looked at last hold, except a failing strong one, which is the first strong one
    // that does not hold.
    @Invariant var checkedConditionsHold: Bool {
        condition >= 0 && condition <= conditionCount
            && (failing == 0 || (strong[failing - 1] && !holds(failing)
                && (1..<failing).allSatisfy { number in !strong[number - 1] || holds(number) }))
            && (position != .judge || (1..<conditionCount + 1).allSatisfy { number in
                !strong[number - 1] || holds(number)
            })
    }

    /// Reconstruct the condition from the supplied graph facts without using the decision helper. When several
    /// conditions exclude the component, the verdict must name the first failing strong condition; otherwise an
    /// unfair verdict names the first failing weak condition.
    func conditionHasWitness(_ number: Int) -> Bool {
        let takesAction = (0..<targets.count).contains { edge in takes[edge * conditionCount + number - 1] }
        let enabledSomewhere = (0..<nodeCount).contains { place in enabled[place * conditionCount + number - 1] }
        let disabledSomewhere = (0..<nodeCount).contains { place in !enabled[place * conditionCount + number - 1] }
        return takesAction || (strong[number - 1] ? !enabledSomewhere : disabledSomewhere)
    }

    @Invariant var failingConditionKeepsInputOrder: Bool {
        (verdict != .reducible || (failing > 0 && failing <= conditionCount && (1..<failing).allSatisfy { number in
            !strong[number - 1] || conditionHasWitness(number)
        })) && (verdict != .unfair || (condition > 0 && condition <= conditionCount && (1..<condition).allSatisfy { number in
            conditionHasWitness(number)
        }))
    }

    // The verdict says what the definition says.
    @Invariant var verdictMatchesTheConditions: Bool {
        let allHold = (1..<conditionCount + 1).allSatisfy { number in holds(number) }
        let strongHold = (1..<conditionCount + 1).allSatisfy { number in !strong[number - 1] || holds(number) }
        let fairWhenAllHold = verdict == .fair && allHold
        let unfairWhenOnlyStrongHold = verdict == .unfair && strongHold && !allHold
        let reducedWhenAStrongOneFails = verdict == .reducible && !strongHold && failing > 0
            && remaining == Set((1..<nodeCount + 1).filter { place in !enables(failing, at: place) })
        return position != .finished || fairWhenAllHold || unfairWhenOnlyStrongHold || reducedWhenAStrongOneFails
    }

    // Each condition of a fair component has its own concrete witness: a taken edge or the required enabledness
    // fact. A closed walk through all nodes and edges of a strongly connected component therefore meets them all.
    @Invariant var fairHasEveryConditionWitness: Bool {
        verdict != .fair || (0..<conditionCount).allSatisfy { number in
            let takesAction = (0..<targets.count).contains { edge in takes[edge * conditionCount + number] }
            let enabledSomewhere = (0..<nodeCount).contains { place in enabled[place * conditionCount + number] }
            let disabledSomewhere = (0..<nodeCount).contains { place in !enabled[place * conditionCount + number] }
            return takesAction || (strong[number] ? !enabledSomewhere : disabledSomewhere)
        }
    }

    // An unfair verdict identifies an action that no edge takes and every node enables. This condition is weak, so
    // no cycle in the component can be fair.
    @Invariant var unfairHasBlockingWeakCondition: Bool {
        verdict != .unfair || (condition > 0 && condition <= conditionCount && !strong[condition - 1]
            && (0..<targets.count).allSatisfy { edge in !takes[edge * conditionCount + condition - 1] }
            && (0..<nodeCount).allSatisfy { place in enabled[place * conditionCount + condition - 1] })
    }

    // A reduction always makes progress: the failing strong condition is enabled somewhere, so at least one node
    // leaves the component, and its action is taken nowhere in it, so no fair cycle uses a node that leaves. The
    // caller searches `remaining` again; this is why that search ends.
    @Invariant var reductionShrinksTheComponent: Bool {
        verdict != .reducible || (failing > 0 && failing <= conditionCount && strong[failing - 1]
            && remaining.count < nodeCount
            && (0..<targets.count).allSatisfy { edge in !takes[edge * conditionCount + failing - 1] }
            && remaining == Set((1..<nodeCount + 1).filter { place in !enabled[(place - 1) * conditionCount + failing - 1] }))
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
}

extension FairComponentVerdict.Configuration {
    /// A step limit no run reaches: every run takes two steps.
    package var stepBound: Int { 3 }
}
