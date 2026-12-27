import SwiftTLA
import SwiftTLAMacros

/// Is there a behavior that, from some `from` state, stays inside `within` forever, keeps every fairness promise,
/// and passes a `meeting` state infinitely often? Every temporal claim the checker decides asks this once.
///
/// Out loud: split the states of `within` into groups that reach one another, judge each group, and when part of
/// a group might still work, split that part and judge its groups before the groups still waiting. A fair group
/// that holds a `meeting` state and that some `from` state reaches inside `within` is the loop's home.
@TLAModel
struct FairLoopSearch {
    @Outputs enum Output: Hashable, Sendable {
        /// The fair groups that meet `meeting`, in the order they were found. Which one `from` reaches is a path
        /// search the holder makes next.
        /// Rejected groups include every group sent for reduction, in judgment order, regardless of `meeting`.
        case found(groups: [Set<Int>], rejected: [Set<Int>])
    }

    @Owned private(set) var splitter = TarjanSplitter()
    @Owned private(set) var judge = GroupJudge()

    private(set) var searching = false
    private(set) var graph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    private(set) var fairness = Fairness(strong: [], takes: [], enabled: [])
    private(set) var meeting: [Bool] = []
    /// Groups still to judge, the next last, so taking it and adding a split's groups in front cost only those groups.
    private(set) var waiting: [Set<Int>] = []
    /// The part of a rejected group still to split, or empty.
    private(set) var retry: Set<Int> = []
    private(set) var fair: [Set<Int>] = []
    private(set) var rejected: [Set<Int>] = []

    /// Only the holder asks. A new question starts over, so it never refuses.
    @Action mutating func search(graph: StateGraph, fairness: Fairness, within: StateSet, meeting: StateSet) {
        splitter.split(graph: graph, Set((1..<graph.count + 1).filter { state in within.members[state - 1] }))
        judge.load(graph: graph, fairness: fairness)
        self.graph = graph
        self.fairness = fairness
        self.meeting = meeting.members
        waiting = []
        retry = []
        fair = []
        rejected = []
        searching = true
    }

    @Process private static func run() async throws {
        while true {
            try await judgeNext()
        }
    }

    /// One turn of the search: split the part a retry left, else judge the next group, else answer.
    @Step private mutating func judgeNext() throws {
        try #when(searching && !splitter.asked)
        if !retry.isEmpty {
            splitter.split(graph: graph, retry)
            retry = []
        } else if waiting.isEmpty {
            searching = false
            outputs.found(groups: fair.filter { group in group.contains { state in meeting[state - 1] } },
                          rejected: rejected)
        } else {
            let next = waiting[waiting.count - 1]
            waiting.removeLast()
            judge.judge(next)
        }
    }

    @Outputs(of: \Self.splitter)
    private mutating func splitterSaid(_ output: TarjanSplitter.Output) {
        switch output {
        case .split(let groups):
            waiting.append(contentsOf: (0..<groups.count).map { at in groups[groups.count - 1 - at] })
        }
    }

    @Outputs(of: \Self.judge)
    private mutating func judgeSaid(_ output: GroupJudge.Output) {
        switch output {
        case .fair(let group): fair.append(group)
        case .unfair(let group): rejected.append(group)
        case .retry(let group, let part):
            rejected.append(group)
            retry = part
        }
    }

    /// The number of promises.
    var promises: Int { fairness.strong.count }

    /// The states `seen` reaches inside `nodes`, by at most `rounds` edges.
    func reach(_ seen: Set<Int>, inside nodes: Set<Int>, rounds: Int) -> Set<Int> {
        let next = Set((1..<graph.count + 1).filter { state in
            nodes.contains(state) && (seen.contains(state) || seen.contains { source in
                (graph.offsets[source - 1]..<graph.offsets[source]).contains { edge in graph.targets[edge] == state }
            })
        })
        return rounds == 0 ? seen : reach(next, inside: nodes, rounds: rounds - 1)
    }

    /// Every state of `group` reaches every other inside it.
    func connected(_ group: Set<Int>) -> Bool {
        group.allSatisfy { state in reach(Set([state]), inside: group, rounds: graph.count) == group }
    }

    /// Promise `promise` holds in `group`: the group takes its action, or a weak promise is off somewhere in it, or
    /// a strong one is off everywhere in it. Stated over the question, so the claim reads no output of the judge.
    func keeps(_ promise: Int, in group: Set<Int>) -> Bool {
        let taken = group.contains { state in
            (graph.offsets[state - 1]..<graph.offsets[state]).contains { edge in
                group.contains(graph.targets[edge]) && fairness.takes[edge * promises + promise - 1]
            }
        }
        let off = group.filter { state in !fairness.enabled[(state - 1) * promises + promise - 1] }
        return taken || (fairness.strong[promise - 1] ? off.count == group.count : !off.isEmpty)
    }

    /// A fair group is a nonempty group of states that reach one another, and it keeps every promise.
    @Invariant var fairGroupsAreFair: Bool {
        fair.allSatisfy { group in
            !group.isEmpty && connected(group) && (1..<promises + 1).allSatisfy { promise in keeps(promise, in: group) }
        }
    }

    /// A retry splits a strictly smaller part of the group it came from.
    @Invariant var retriesShrink: Bool {
        retry.isEmpty || (!rejected.isEmpty && retry.isSubset(of: rejected[rejected.count - 1])
            && retry.count < rejected[rejected.count - 1].count)
    }

    /// Once asked, the search answers.
    @Temporal var finishes: TemporalProperty { .leadsTo(searching, !searching) }
}
