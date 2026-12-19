import SwiftTLA
import SwiftTLAMacros

/// Whether a strongly connected component can hold a fair behavior, and if a strong condition rules it out, which
/// states remain to search again.
///
/// The component comes from the configuration: nodes numbered from one, in state order, and the edges that stay inside
/// it, positions `offsets[n] + 1` through `offsets[n + 1]` of `targets`. Fairness comes as `conditionCount` conditions,
/// in the caller's order, `strong[c]` for a strong one. `takes[(e - 1) * conditionCount + c]` says whether edge `e`
/// takes condition `c + 1`'s action, and `enabled[(n - 1) * conditionCount + c]` whether that action is enabled in node
/// `n`.
///
/// The caller supplies one strongly connected component from StronglyConnectedComponents. Strong connectivity is
/// necessary for the existence assertion (a closed walk through every node and edge). This model checks the fairness
/// witnesses for that walk and the conditions excluding all or part of a component, independently of SCC discovery.
/// A condition holds in the component when its action is taken on an edge inside it, or, for a weak condition, when it
/// is disabled in some node, and for a strong one, when it is enabled in none.
///
/// Output: `verdict`. `.fair` when every condition holds. `.reducible` when a strong condition does not hold: the first
/// such, in the caller's order, is `failing`, and `remaining` lists the nodes where its action is not enabled, which the
/// caller searches again. `.unfair` when every strong condition holds and a weak one does not.
///
/// The steps of `LivenessChecker.fairComponents` and `isFair` (LivenessChecker.swift) for one component, and where each
/// one is here:
///
/// | Statement of `fairComponents` / `isFair`                                | Here |
/// |-------------------------------------------------------------------------|------|
/// | `fairness.compactMap { $0.isStrong ... isFair(...) ? nil : $0.scope }.first` | `checkStrong`: the strong conditions in order, until one does not hold |
/// | `let reduced = component.filter { enabled[action]?[$0] != true }`        | `reduce`: `remaining` |
/// | `fairness.contains(where: { !isFair($0, ...) })`                         | `checkAll`: every condition in order |
/// | `let taken = component.contains { ... matches(edge, scope) && component.contains(edge.target) }` | `holds`: `taken` |
/// | `condition.isStrong ? enabledStates.isEmpty : enabledStates.count < component.count` | `holds`: `enabledNowhere`, `disabledSomewhere` |
@Fair
@TLAModel
package struct FairComponentVerdict {
    package enum Location: String, CaseIterable, Sendable {
        case checkStrong, reduce, checkAll
        case done = "Done"
    }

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

    /// The last condition looked at, zero before the first.
    private(set) package var condition: Int = 0
    /// The first strong condition that does not hold, zero while there is none.
    private(set) package var failing: Int = 0
    /// The nodes where the failing condition's action is not enabled.
    private(set) package var remaining: Set<Int> = []
    private(set) package var verdict: Verdict = .undecided
    private(set) package var pc: Location = .checkStrong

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
        let hasValidTargets = hasOrderedOffsets && (0..<targets.count).allSatisfy { position in
            targets[position] >= 1 && targets[position] <= nodeCount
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

    @Action mutating func checkStrong() throws {
        try #when(pc == .checkStrong)
        if condition == conditionCount {
            condition = 0
            pc = .checkAll
        } else if strong[condition] && !holds(condition + 1) {
            condition += 1
            failing = condition
            pc = .reduce
        } else {
            condition += 1
        }
    }

    @Action mutating func reduce() throws {
        try #when(pc == .reduce)
        remaining = Set((1..<nodeCount + 1).filter { place in !enables(failing, at: place) })
        verdict = .reducible
        pc = .done
    }

    @Action mutating func checkAll() throws {
        try #when(pc == .checkAll)
        if condition == conditionCount {
            verdict = .fair
            pc = .done
        } else if !holds(condition + 1) {
            condition += 1
            verdict = .unfair
            pc = .done
        } else {
            condition += 1
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(pc == .done)
    }

    // The conditions before the one looked at last hold, except a failing strong one, which is the first strong one
    // that does not hold.
    @Invariant var checkedConditionsHold: Bool {
        condition >= 0 && condition <= conditionCount
            && (failing == 0 || (strong[failing - 1] && !holds(failing)
                && (1..<failing).allSatisfy { number in !strong[number - 1] || holds(number) }))
            && (pc != .checkAll || (1..<conditionCount + 1).allSatisfy { number in
                !strong[number - 1] || holds(number)
            })
    }

    // The verdict says what the definition says.
    @Invariant var verdictMatchesTheConditions: Bool {
        let allHold = (1..<conditionCount + 1).allSatisfy { number in holds(number) }
        let strongHold = (1..<conditionCount + 1).allSatisfy { number in !strong[number - 1] || holds(number) }
        let fairWhenAllHold = verdict == .fair && allHold
        let unfairWhenOnlyStrongHold = verdict == .unfair && strongHold && !allHold
        let reducedWhenAStrongOneFails = verdict == .reducible && !strongHold && failing > 0
            && remaining == Set((1..<nodeCount + 1).filter { place in !enables(failing, at: place) })
        return pc != .done || fairWhenAllHold || unfairWhenOnlyStrongHold || reducedWhenAStrongOneFails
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

    @Temporal var terminates: TemporalProperty { .eventually(pc == .done) }
}

extension FairComponentVerdict.Configuration {
    /// A step limit no run reaches: each condition is looked at at most twice, and three more steps end the run.
    package var stepBound: Int { 2 * conditionCount + 4 }
}
