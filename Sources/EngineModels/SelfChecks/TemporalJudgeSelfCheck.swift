import SwiftTLA
import SwiftTLAMacros

/// Ask the production judge one question from TemporalCases.tla, claim 2: is the target eventually reached?
/// All supplied states are reachable from state 1. Actions retain their original labels after grouping by source.
@TLAModel
struct TemporalJudgeSelfCheck {
    let offsets: [Int]
    let targets: [Int]
    let labels: [Int]
    let strong: [Bool]
    let takes: [Bool]
    let enabled: [Bool]
    let target: Int
    /// RefTemporal codes: 1 satisfied, 2 violated, 3 vacuous.
    let expected: Int
    let expectedLoop: [Int]
    let expectedEdges: [Int]

    @Owned private(set) var judge = TemporalJudge()
    private(set) var started = false
    private(set) var requested = false
    private(set) var supplied = false
    private(set) var answered = false
    private(set) var fault = false

    init(offsets: [Int], targets: [Int], labels: [Int], strong: [Bool], takes: [Bool], enabled: [Bool],
         target: Int, expected: Int, expectedLoop: [Int], expectedEdges: [Int]) {
        self.offsets = offsets
        self.targets = targets
        self.labels = labels
        self.strong = strong
        self.takes = takes
        self.enabled = enabled
        self.target = target
        self.expected = expected
        self.expectedLoop = expectedLoop
        self.expectedEdges = expectedEdges
    }

    var count: Int { offsets.count - 1 }

    @Fair @Action mutating func begin() throws {
        try #when(!started)
        let graph = StateGraph(count: count, offsets: offsets, targets: targets, initial: [1])
        let fairness = Fairness(strong: strong, takes: takes, enabled: enabled)
        let input = TemporalGraph(graph: graph, fairness: fairness,
            stateRanks: (1..<count + 1).map { state in state }, actionRanks: [labels.count + 1] + labels)
        judge.judge(input: input, formula: [TemporalClause(kind: .eventually, children: 0)],
                    safetyPrefixes: false, fairnessAvailable: true)
        started = true
    }

    @Fair @Action mutating func respond() throws {
        try #when(requested && !supplied && !answered)
        let truth = (1..<count + 1).map { state in state == target }
        try judge.evaluated(TemporalNode(kind: .eventually, children: 0, states: truth, moves: [], trigger: []))
        supplied = true
    }

    @Outputs(of: \Self.judge)
    private mutating func reported(_ output: TemporalJudge.Output) {
        switch output {
        case .evaluate(let index, let mask, let safety):
            fault = fault || requested || answered || index != 1 || safety
                || mask.members != Array(repeating: true, count: count)
            requested = true
        case .trigger:
            fault = true
        case .answer(let result):
            fault = fault || answered || !supplied || !matches(result)
            answered = true
        }
    }

    /// The failing cases here have a unique shortest lasso rooted at state 1. Edge zero means stutter.
    func matches(_ result: TemporalResult) -> Bool {
        let verdict = (expected == 1 && result.status == .satisfied) || (expected == 2 && result.status == .violated)
            || (expected == 3 && result.status == .vacuous)
        let rooted = expected == 2 ? result.trace.path == [1] : result.trace.path.isEmpty
        return verdict && rooted && result.trace.loop == expectedLoop && result.trace.edges == expectedEdges
    }

    @Invariant var agreesWithReference: Bool { !fault }
    @Reachable var received: Bool { answered }
    // A caller that never starts would satisfy "started leads to answered".
    @Eventually var answers: Bool { answered }
}
