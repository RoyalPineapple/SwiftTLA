import SwiftTLA
import SwiftTLAMacros

/// One request to the production cycle search. A fair start and a fair process must deliver exactly one answer.
@TLAModel
struct FairCycleSearchSelfCheck {
    let offsets: [Int]
    let targets: [Int]
    let ranks: [Int]
    let strong: [Bool]
    let takes: [Bool]
    let enabled: [Bool]
    let required: [Bool]
    let root: Int
    @Owned private(set) var search = FairCycleSearch()
    private(set) var started = false
    private(set) var answers: Int = 0
    private(set) var found = false
    private(set) var cycle: [Int] = []
    private(set) var cycleEdges: [Int] = []

    init(offsets: [Int], targets: [Int], ranks: [Int], strong: [Bool], takes: [Bool],
         enabled: [Bool], required: [Bool], root: Int) {
        self.offsets = offsets
        self.targets = targets
        self.ranks = ranks
        self.strong = strong
        self.takes = takes
        self.enabled = enabled
        self.required = required
        self.root = root
    }

    var nodeCount: Int { offsets.count - 1 }
    var conditionCount: Int { strong.count }

    @Assumption var validConfiguration: Bool {
        let hasOffsetShape = nodeCount >= 1 && offsets.count == nodeCount + 1
            && offsets[0] == 0 && offsets[nodeCount] == targets.count
        let hasOrderedOffsets = hasOffsetShape && (0..<nodeCount).allSatisfy { number in
            offsets[number] <= offsets[number + 1]
        }
        let hasValidTargets = hasOrderedOffsets && (0..<targets.count).allSatisfy { slot in
            targets[slot] >= 1 && targets[slot] <= nodeCount
        }
        return hasValidTargets && ranks.count == targets.count && ranks.allSatisfy { rank in rank > 0 }
            && takes.count == targets.count * conditionCount
            && enabled.count == nodeCount * conditionCount
            && required.count == nodeCount
            && root >= 1 && root <= nodeCount
    }

    @Fair @Action mutating func begin() throws {
        try #when(!started)
        search.find(graph: StateGraph(count: nodeCount, offsets: offsets, targets: targets, initial: []),
                    ranks: ranks, fairness: Fairness(strong: strong, takes: takes, enabled: enabled),
                    required: StateSet(members: required), root: root)
        started = true
    }

    @Outputs(of: \Self.search)
    private mutating func reported(_ output: FairCycleSearch.Output) {
        switch output {
        case .answer(let success, let nodes, let edges):
            answers += 1
            found = success
            cycle = nodes
            cycleEdges = edges
        }
    }

    @Invariant var oneAnswerWhenIdle: Bool {
        answers == (started && !search.searching ? 1 : 0)
    }

    @Invariant var answerMatchesSearch: Bool {
        answers == 0 || (found == search.found && cycle == search.cycle && cycleEdges == search.cycleEdges)
    }

    @Temporal var terminates: TemporalProperty { .eventually(answers == 1) }
}
