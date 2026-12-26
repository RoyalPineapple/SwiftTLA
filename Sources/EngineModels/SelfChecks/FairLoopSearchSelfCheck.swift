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
    private(set) var answer: [StateSet] = []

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

    @Fair @Action mutating func advance() throws {
        try #when(started && !answered)
        try loops.judgeNext()
    }

    @Outputs(of: \Self.loops)
    private mutating func reported(_ output: FairLoopSearch.Output) {
        switch output {
        case .found(let groups):
            answer = groups
            answered = true
        }
    }

    /// The answer lists every fair group once, in search order.
    @Invariant var answerMatchesGroups: Bool {
        !answered || (answer.count == loops.fair.count && (0..<answer.count).allSatisfy { index in
            (1..<count + 1).allSatisfy { state in
                answer[index].members[state - 1] == loops.fair[index].contains(state)
            }
        })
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
