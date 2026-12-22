import SwiftTLA
import SwiftTLAMacros

/// Judges whether a group of states can hold a behavior that keeps every fairness promise.
///
/// Out loud: a promise holds in a group when the group takes its action, or when a weak promise is
/// off somewhere in the group, or when a strong promise is off everywhere in it. If a strong promise
/// fails, the states where it is off might still hold a fair behavior: retry with those.
@TLAModel(outputs: GroupJudgeOutput.self)
struct GroupJudge {
    let nodeCount: Int
    let offsets: [Int]
    let targets: [Int]
    let conditionCount: Int
    let strong: [Bool]
    /// `takes[edge * conditionCount + c - 1]`: the edge takes promise `c`'s action.
    let takes: [Bool]
    /// `enabled[(state - 1) * conditionCount + c - 1]`: promise `c`'s action is on in `state`.
    let enabled: [Bool]

    /// Every set of states: the values a group can take.
    var everySet: Set<Set<Int>> { Set<Int>.all(subsetsOf: 1..<nodeCount + 1) }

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

    @Action mutating func judge(@In(\Self.everySet) _ group: Set<Int>) throws {
        let failing = firstFailingStrong(in: group)
        if failing > 0 {
            outputs.retry(group: group, with: Set(group.filter { state in !on(failing, at: state) }))
        } else if (1..<conditionCount + 1).allSatisfy({ promise in holds(promise, in: group) }) {
            outputs.fair(group: group)
        } else {
            outputs.unfair(group: group)
        }
    }

    func on(_ promise: Int, at state: Int) -> Bool {
        enabled[(state - 1) * conditionCount + promise - 1]
    }

    func taken(_ promise: Int, in group: Set<Int>) -> Bool {
        group.contains { state in
            (offsets[state - 1]..<offsets[state]).contains { edge in
                group.contains(targets[edge]) && takes[edge * conditionCount + promise - 1]
            }
        }
    }

    func holds(_ promise: Int, in group: Set<Int>) -> Bool {
        taken(promise, in: group) || (strong[promise - 1]
            ? group.allSatisfy { state in !on(promise, at: state) }
            : group.contains { state in !on(promise, at: state) })
    }

    /// The first strong promise that fails in the group, or 0.
    func firstFailingStrong(in group: Set<Int>) -> Int {
        let failing = (1..<conditionCount + 1).filter { promise in strong[promise - 1] && !holds(promise, in: group) }
        return failing.isEmpty ? 0 : failing[0]
    }
}

@Outputs enum GroupJudgeOutput: Hashable, Sendable {
    case fair(group: Set<Int>)
    case unfair(group: Set<Int>)
    case retry(group: Set<Int>, with: Set<Int>)
}
