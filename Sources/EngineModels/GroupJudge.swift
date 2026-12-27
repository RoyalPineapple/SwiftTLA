import SwiftTLA
import SwiftTLAMacros

/// Judges whether a group of states can hold a behavior that keeps every fairness promise.
///
/// Out loud: a promise holds in a group when the group takes its action, or when a weak promise is
/// off somewhere in the group, or when a strong promise is off everywhere in it. If a strong promise
/// fails, the states where it is off might still hold a fair behavior: retry with those.
@TLAModel
struct GroupJudge {
    @Outputs enum Output: Hashable, Sendable {
        case fair(group: Set<Int>)
        case unfair(group: Set<Int>)
        case retry(group: Set<Int>, with: Set<Int>)
    }
    private(set) var graph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    /// The promises, laid out as `Fairness` says.
    private(set) var fairness = Fairness(strong: [], takes: [], enabled: [])

    /// Only the holder asks: the graph and promises the groups to judge come from.
    @Action mutating func load(graph: StateGraph, fairness: Fairness) {
        self.graph = graph
        self.fairness = fairness
    }

    var offsets: [Int] { graph.offsets }
    var targets: [Int] { graph.targets }
    var conditionCount: Int { fairness.strong.count }
    var strong: [Bool] { fairness.strong }
    var takes: [Bool] { fairness.takes }
    var enabled: [Bool] { fairness.enabled }

    /// Only the holder asks, with a group of the loaded graph.
    @Action mutating func judge(_ group: Set<Int>) {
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
