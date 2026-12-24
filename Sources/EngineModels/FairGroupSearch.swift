import SwiftTLA
import SwiftTLAMacros

/// Finds the groups of states where a behavior could loop forever and keep every fairness promise.
///
/// Out loud: split the states into groups that reach one another, judge each group, and when part of a
/// group might still work, split that part and judge its groups before the groups still waiting.
///
/// [dent] FairLoopSearch answers the same question with the graph as state; this copy stays until its tests
/// (FairGroupSearchTests, LivenessSelfCheck, the mutants) move to FairLoopSearch.
///
/// The same search as `LivenessChecker.fairComponents`, as a composition; the checker still runs its own loop
/// until it is switched to this model. The splitter is Tarjan's algorithm, run as its own process; the judge
/// decides one group in one step. The caller removes edges it does not allow before it numbers the graph, and
/// numbers each state's edges in the order the checker walks them, which fixes the order of the groups.
@TLAModel
struct FairGroupSearch {
    @Outputs enum Output: Hashable, Sendable {
        case found(fair: [Set<Int>], rejected: [Set<Int>])
    }
    enum Phase: String, CaseIterable, Sendable {
        case ready, searching, done
    }

    /// The graph: states 1...nodeCount; the edges of state `s` are `targets[offsets[s - 1]..<offsets[s]]`.
    let nodeCount: Int
    let offsets: [Int]
    let targets: [Int]
    /// The fairness promises: whether each is strong, which edges take it and where it is on.
    let conditionCount: Int
    let strong: [Bool]
    let takes: [Bool]
    let enabled: [Bool]

    @Owned private(set) var splitter: TarjanSplitter
    @Owned private(set) var judge: GroupJudge

    private(set) var phase: Phase = .ready
    /// Groups still to judge, the next last, so taking it and adding a split's groups in front cost only those groups.
    private(set) var waiting: [Set<Int>] = []
    /// The part of a rejected group still to split, or empty.
    private(set) var retry: Set<Int> = []
    private(set) var fair: [Set<Int>] = []
    private(set) var rejected: [Set<Int>] = []

    init(nodeCount: Int, offsets: [Int], targets: [Int], conditionCount: Int, strong: [Bool], takes: [Bool],
         enabled: [Bool]) {
        self.nodeCount = nodeCount
        self.offsets = offsets
        self.targets = targets
        self.conditionCount = conditionCount
        self.strong = strong
        self.takes = takes
        self.enabled = enabled
        splitter = TarjanSplitter()
        judge = GroupJudge()
    }

    @Action mutating func findFairGroups() throws {
        try #when(phase == .ready)
        splitter.split(graph: graph, Set(1..<nodeCount + 1))
        judge.load(graph: graph, fairness: Fairness(strong: strong, takes: takes, enabled: enabled))
        phase = .searching
    }

    /// One turn of the search: split the part a retry left, else judge the next group, else answer.
    ///
    /// This wants to be `@Process run() { while try await judgeNext() {} }`, but a model that holds members
    /// cannot have a process of its own yet, so the caller drives it, and promises to (`@Fair`).
    @Fair @Action mutating func judgeNext() throws {
        try #when(phase == .searching && !splitter.asked)
        if !retry.isEmpty {
            splitter.split(graph: graph, retry)
            retry = []
        } else if waiting.isEmpty {
            phase = .done
            outputs.found(fair: fair, rejected: rejected)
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

    var graph: StateGraph { StateGraph(count: nodeCount, offsets: offsets, targets: targets, initial: []) }

    /// The states `seen` reaches inside `nodes`, by at most `rounds` edges.
    func reach(_ seen: Set<Int>, inside nodes: Set<Int>, rounds: Int) -> Set<Int> {
        let next = Set((1..<nodeCount + 1).filter { state in
            nodes.contains(state) && (seen.contains(state) || seen.contains { source in
                (offsets[source - 1]..<offsets[source]).contains { edge in targets[edge] == state }
            })
        })
        return rounds == 0 ? seen : reach(next, inside: nodes, rounds: rounds - 1)
    }

    /// Every state of `group` reaches every other inside it.
    func connected(_ group: Set<Int>) -> Bool {
        group.allSatisfy { state in reach(Set([state]), inside: group, rounds: nodeCount) == group }
    }

    func count(_ groups: [Set<Int>]) -> Int {
        groups.reduce(0) { total, group in total + group.count }
    }

    func states(_ groups: [Set<Int>]) -> Set<Int> {
        Set((1..<nodeCount + 1).filter { state in groups.contains { group in group.contains(state) } })
    }

    /// Promise `promise` holds in `group`: the group takes its action, or a weak promise is off somewhere in it,
    /// or a strong one is off everywhere in it. The judge's rule, stated over the configuration so the claim reads
    /// no output of the judge. It cannot catch a wrong rule; the comparison with today's checker does.
    func keeps(_ promise: Int, in group: Set<Int>) -> Bool {
        let taken = group.contains { state in
            (offsets[state - 1]..<offsets[state]).contains { edge in
                group.contains(targets[edge]) && takes[edge * conditionCount + promise - 1]
            }
        }
        let off = group.filter { state in !enabled[(state - 1) * conditionCount + promise - 1] }
        return taken || (strong[promise - 1] ? off.count == group.count : !off.isEmpty)
    }

    /// No state is in two fair groups, or in a fair group and a group still waiting.
    @Invariant var fairAndWaitingGroupsNeverOverlap: Bool {
        count(fair + waiting) == states(fair + waiting).count
    }

    /// A fair group is a nonempty group of states that reach one another, and it keeps every promise.
    @Invariant var fairGroupsAreFair: Bool {
        fair.allSatisfy { group in
            !group.isEmpty && connected(group)
                && (1..<conditionCount + 1).allSatisfy { promise in keeps(promise, in: group) }
        }
    }

    /// When the search answers, every state was judged: it is in a fair group or a rejected one.
    @Invariant var everyStateIsJudged: Bool {
        phase != .done || states(fair + rejected).count == nodeCount
    }

    /// A retry splits a strictly smaller part of the group it came from.
    @Invariant var retriesShrink: Bool {
        retry.isEmpty || (!rejected.isEmpty && retry.isSubset(of: rejected[rejected.count - 1])
            && retry.count < rejected[rejected.count - 1].count)
    }

    /// Once asked, the search answers.
    @Temporal var finishes: TemporalProperty { .leadsTo(phase == .searching, phase == .done) }
}
