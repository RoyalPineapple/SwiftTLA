import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLAMacros

/// Planted bug: when a strong promise fails, retry with the whole group instead of the states where it is off.
@TLAModel
struct MutantJudge {
    @Outputs enum MutantJudgeOutput: Hashable, Sendable {
        case fair(group: Set<Int>)
        case unfair(group: Set<Int>)
        case retry(group: Set<Int>, with: Set<Int>)
    }
    let nodeCount: Int
    let offsets: [Int]
    let targets: [Int]
    let conditionCount: Int
    let strong: [Bool]
    let takes: [Bool]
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
            outputs.retry(group: group, with: group)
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

    func firstFailingStrong(in group: Set<Int>) -> Int {
        let failing = (1..<conditionCount + 1).filter { promise in strong[promise - 1] && !holds(promise, in: group) }
        return failing.isEmpty ? 0 : failing[0]
    }
}
/// Planted bug: the search with the judge above. `retriesShrink` must catch it.
@TLAModel
struct MutantFairGroupSearch {
    @Outputs enum MutantFairGroupSearchOutput: Hashable, Sendable {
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
    @Owned private(set) var judge: MutantJudge

    private(set) var phase: Phase = .ready
    /// Groups still to judge, the next first.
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
        judge = MutantJudge(nodeCount: nodeCount, offsets: offsets, targets: targets, conditionCount: conditionCount,
                           strong: strong, takes: takes, enabled: enabled)
    }

    @Action mutating func findFairGroups() throws {
        try #when(phase == .ready)
        splitter.split(graph: StateGraph(count: nodeCount, offsets: offsets, targets: targets, initial: []),
                       Set(1..<nodeCount + 1))
        phase = .searching
    }

    @Fair @Action mutating func judgeNext() throws {
        try #when(phase == .searching && !splitter.asked)
        if !retry.isEmpty {
            splitter.split(graph: StateGraph(count: nodeCount, offsets: offsets, targets: targets, initial: []), retry)
            retry = []
        } else if waiting.isEmpty {
            phase = .done
            outputs.found(fair: fair, rejected: rejected)
        } else {
            let next = waiting[0]
            waiting = Array(waiting.dropFirst())
            try judge.judge(next)
        }
    }

    @Outputs(of: \Self.splitter)
    private mutating func splitterSaid(_ output: TarjanSplitter.Output) {
        switch output {
        case .split(let groups): waiting = groups + waiting
        }
    }

    @Outputs(of: \Self.judge)
    private mutating func judgeSaid(_ output: MutantJudge.MutantJudgeOutput) {
        switch output {
        case .fair(let group): fair.append(group)
        case .unfair(let group): rejected.append(group)
        case .retry(let group, let part):
            rejected.append(group)
            retry = part
        }
    }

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

/// Planted bug: nobody promises to keep calling `judgeNext`. `finishes` must fail, which shows it is not
/// satisfied for free.
@TLAModel
struct UnpromisedFairGroupSearch {
    @Outputs enum UnpromisedFairGroupSearchOutput: Hashable, Sendable {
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
    /// Groups still to judge, the next first.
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
        splitter.split(graph: StateGraph(count: nodeCount, offsets: offsets, targets: targets, initial: []),
                       Set(1..<nodeCount + 1))
        judge.load(graph: StateGraph(count: nodeCount, offsets: offsets, targets: targets, initial: []),
                   fairness: Fairness(strong: strong, takes: takes, enabled: enabled))
        phase = .searching
    }

    @Action mutating func judgeNext() throws {
        try #when(phase == .searching && !splitter.asked)
        if !retry.isEmpty {
            splitter.split(graph: StateGraph(count: nodeCount, offsets: offsets, targets: targets, initial: []), retry)
            retry = []
        } else if waiting.isEmpty {
            phase = .done
            outputs.found(fair: fair, rejected: rejected)
        } else {
            let next = waiting[0]
            waiting = Array(waiting.dropFirst())
            judge.judge(next)
        }
    }

    @Outputs(of: \Self.splitter)
    private mutating func splitterSaid(_ output: TarjanSplitter.Output) {
        switch output {
        case .split(let groups): waiting = groups + waiting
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
