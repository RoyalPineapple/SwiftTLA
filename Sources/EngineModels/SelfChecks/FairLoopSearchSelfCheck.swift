import SwiftTLA
import SwiftTLAMacros

/// Ask the production loop search one question so a finite check can run it to an answer.
@TLAModel
struct FairLoopSearchSelfCheck {
    let offsets: [Int]
    let targets: [Int]
    let strong: [Bool]
    let takes: [Bool]
    let enabled: [Bool]
    @Owned private(set) var loops = FairLoopSearch()
    private(set) var started = false
    private(set) var answered = false
    private(set) var answer: [Set<Int>] = []
    private(set) var rejected: [Set<Int>] = []

    init(offsets: [Int], targets: [Int], strong: [Bool], takes: [Bool], enabled: [Bool]) {
        self.offsets = offsets
        self.targets = targets
        self.strong = strong
        self.takes = takes
        self.enabled = enabled
    }

    var count: Int { offsets.count - 1 }
    var allStates: StateSet { StateSet(members: Array(repeating: true, count: count)) }

    @Fair @Action mutating func begin() throws {
        try #when(!started)
        loops.search(graph: StateGraph(count: count, offsets: offsets, targets: targets, initial: []),
                     fairness: Fairness(strong: strong, takes: takes, enabled: enabled),
                     within: allStates, meeting: allStates)
        started = true
    }

    @Outputs(of: \Self.loops)
    private mutating func reported(_ output: FairLoopSearch.Output) {
        switch output {
        case .found(let groups, let rejected):
            self.rejected = rejected
            answer = groups
            answered = true
        }
    }

    /// With every state in the meeting set, the answer preserves both lists in judgment order.
    @Invariant var answerMatchesGroups: Bool {
        !answered || (answer == loops.fair && rejected == loops.rejected)
    }

    /// A retry can revisit rejected states. A group already accepted is final.
    @Invariant var acceptedGroupsAreDisjoint: Bool {
        (0..<loops.fair.count).allSatisfy { index in
            loops.fair[index].allSatisfy { state in
                !(0..<index).contains { earlier in loops.fair[earlier].contains(state) }
                    && !loops.waiting.contains { pending in pending.contains(state) }
            }
        }
    }

    @Invariant var everyStateJudged: Bool {
        !answered || (1..<count + 1).allSatisfy { state in
            loops.fair.contains { group in group.contains(state) } || loops.rejected.contains { group in group.contains(state) }
        }
    }

    @Temporal var receivesAnswer: TemporalProperty { .leadsTo(started, answered) }
}
