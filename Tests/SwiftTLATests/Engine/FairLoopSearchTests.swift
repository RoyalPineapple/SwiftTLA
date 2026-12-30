@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

private struct GroupProblem: CustomStringConvertible {
    /// `edges[s - 1]` lists state `s`'s edges: target and, per promise, whether the edge takes it.
    let edges: [[(target: Int, takes: [Bool])]]
    let strong: [Bool]
    let enabled: [[Bool]]

    var nodeCount: Int { edges.count }
    var offsets: [Int] { edges.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) } }
    var targets: [Int] { edges.joined().map(\.target) }
    var takes: [Bool] { Array(edges.joined().map(\.takes).joined()) }
    var flatEnabled: [Bool] { Array(enabled.joined()) }
    var description: String {
        "edges \(edges.map { $0.map { "\($0.target)/\($0.takes)" } }) strong \(strong) enabled \(enabled)"
    }

    var configuration: FairLoopSearchSelfCheck.Configuration {
        .init(offsets: offsets, targets: targets, strong: strong,
              takes: takes, enabled: flatEnabled)
    }

    static func random(using generator: inout SeededGenerator, maximumNodes: Int = 5, minimumNodes: Int = 1) -> Self {
        let count = Int.random(in: minimumNodes...maximumNodes, using: &generator)
        let conditions = Int.random(in: 0...2, using: &generator)
        func bits() -> [Bool] { (0..<conditions).map { _ in Int.random(in: 0..<3, using: &generator) == 0 } }
        return .init(
            edges: (1...count).map { _ in
                (0..<Int.random(in: 0...3, using: &generator)).map { _ in (Int.random(in: 1...count, using: &generator), bits()) }
            },
            strong: (0..<conditions).map { _ in Bool.random(using: &generator) },
            enabled: (1...count).map { _ in (0..<conditions).map { _ in Bool.random(using: &generator) } })
    }
}

/// Use a separate SCC implementation and read each promise directly from the labelled input edges.
private func referenceGroups(_ problem: GroupProblem) throws -> (fair: [Set<Int>], rejected: [Set<Int>]) {
    func components(in allowed: Set<Int>) throws -> [Set<Int>] {
        let ordered = allowed.sorted()
        var nodes: [Int: NodeID] = [:]
        for (position, state) in ordered.enumerated() { nodes[state] = NodeID(position) }
        var builder = NumberedGraph.Builder(nodeCapacity: ordered.count)
        for state in ordered {
            builder.addNode(successors: problem.edges[state - 1].compactMap { nodes[$0.target] })
        }
        let partition = try builder.graph().stronglyConnectedComponents()
        return (0..<partition.count).map { number in Set(partition.members(of: number).map { ordered[$0.index] }) }
    }
    var fair: [Set<Int>] = []
    var rejected: [Set<Int>] = []
    func inspect(_ nodes: Set<Int>) throws {
        for group in try components(in: nodes) {
            var weakFailure = false
            var retry: Set<Int>?
            for promise in problem.strong.indices {
                let taken = group.contains { source in
                    problem.edges[source - 1].contains { group.contains($0.target) && $0.takes[promise] }
                }
                if taken { continue }
                let disabled = group.filter { !problem.enabled[$0 - 1][promise] }
                if problem.strong[promise] && disabled.count < group.count {
                    retry = disabled
                    break
                }
                if disabled.isEmpty { weakFailure = true }
            }
            if let retry {
                rejected.append(group)
                if !retry.isEmpty { try inspect(retry) }
            } else if weakFailure {
                rejected.append(group)
            } else {
                fair.append(group)
            }
        }
    }
    try inspect(Set(1...problem.nodeCount))
    return (fair, rejected)
}

private func composedFairGroups(_ problem: GroupProblem) throws -> (fair: [Set<Int>], rejected: [Set<Int>]) {
    var machine = try _CheckedSubject<FairLoopSearchSelfCheck>(configuredWith: problem.configuration)
    try machine.send(.begin)
    let done = try machine._liveState
    try #require(done.answered, "\(problem)")
    // At most n final groups and fewer than n strict reductions.
    #expect(done.answer.count + done.rejected.count < 2 * problem.nodeCount, "\(problem)")
    return (done.answer, done.rejected)
}

struct FairLoopSearchTests {
    @Test("The strict reduction is judged before the next sibling")
    func retriesBeforeSiblings() throws {
        let problem = GroupProblem(edges: [[(2, [false])], [(1, [false])], []],
            strong: [true], enabled: [[false], [true], [false]])
        let answer = try composedFairGroups(problem)
        #expect(answer.rejected == [[1, 2]])
        #expect(answer.fair == [[1], [3]])
    }

    @Test("Meeting filters only fair groups and a fresh search clears earlier judgments")
    func meetingAndRejectionOrder() throws {
        typealias Search = _CheckedSubject<SwiftTLAEngineModels.FairLoopSearch>
        var machine = try Search(configuredWith: .init())
        let all = SwiftTLAEngineModels.StateSet(members: [true, true, true, true])
        let last = SwiftTLAEngineModels.StateSet(members: [false, false, false, true])
        let graph = SwiftTLAEngineModels.StateGraph(count: 4, offsets: [0, 1, 2, 2, 2], targets: [2, 1], initial: [])
        let promise = SwiftTLAEngineModels.Fairness(strong: [true], takes: [false, false],
                                                    enabled: [false, true, true, false])
        // The graph and filtering masks are bound by the caller of this engine child.
        func ask(within: SwiftTLAEngineModels.StateSet, meeting: SwiftTLAEngineModels.StateSet) throws -> [Search.Output] {
            let question = Search.Action.search(graph: graph, fairness: promise, within: within, meeting: meeting)
            var replies: [Search.Output] = []
            var generator = SystemRandomNumberGenerator()
            try MachineRun.run(&machine, input: question, picking: ChoicePicker(using: &generator), admitted: true) { batch, _ in
                replies += batch
            }
            return replies
        }
        let first = try ask(within: all, meeting: last)
        #expect(first == [.found(groups: [[4]], rejected: [[1, 2], [3]])])
        let second = try ask(within: last, meeting: all)
        #expect(second == [.found(groups: [[4]], rejected: [])])
    }

    @Test("The composed search returns the reference fair and rejected groups, in the same order")
    func matchesIndependentSearch() throws {
        var generator = SeededGenerator(state: 0xFA1_6E0)
        var withRejected = 0
        for _ in 0..<1_500 {
            let problem = GroupProblem.random(using: &generator)
            let expected = try referenceGroups(problem)
            let composed = try composedFairGroups(problem)
            #expect(composed.fair == expected.fair, "\(problem)")
            #expect(composed.rejected == expected.rejected, "\(problem)")
            if !expected.rejected.isEmpty { withRejected += 1 }
        }
        print("fair groups: 1500 graphs compared; \(withRejected) with rejected groups")
        #expect(withRejected > 100)
    }

    @Test("Every member turn taken in place gives the state and requests that the checked step gives")
    func inPlaceTurnsMatchTheirCopies() throws {
        typealias Search = _CheckedSubject<SwiftTLAEngineModels.FairLoopSearch>
        var generator = SeededGenerator(state: 0x1A_57)
        var inPlace = 0
        for _ in 0..<80 {
            let problem = GroupProblem.random(using: &generator, maximumNodes: 6)
            var machine = try Search(configuredWith: .init())
            let all = SwiftTLAEngineModels.StateSet(members: Array(repeating: true, count: problem.nodeCount))
            let action: Search.Action = .search(
                graph: .init(count: problem.nodeCount, offsets: problem.offsets, targets: problem.targets, initial: []),
                fairness: .init(strong: problem.strong, takes: problem.takes, enabled: problem.flatEnabled),
                within: all, meeting: all)
            var roster: [_OwnedTurn] = []
            try machine._systemModelForStep()._turns { roster.append($0) }
            #expect(roster.map(\.number) == [1, 2, 3, 4, 5])
            #expect(roster.map(\.box) == [0, 1, 1, 1, 1])
            #expect(roster.map(\.turn) == [1, 1, 2, 3, 4])
            let before = inPlace
            var started: Search?
            try machine.visitLive(action, inputOnly: true, admitted: true) { step in
                try #require(started == nil)
                started = step.successor
                return true
            }
            machine = try #require(started)
            // Every state of the run: each inside step on a copy, and the same step in place on another copy.
            while true {
                let source = try machine._systemModelForStep()
                var next: Search?
                try source._turns { turn in
                    var copy: MachineStep<Search>?
                    try machine.visitSite(turn.number, on: machine.row, for: nil, services: nil) { event in
                        guard case .step(let step) = event, step.visible else { return true }
                        try #require(copy == nil)
                        copy = step
                        return true
                    }
                    var held = source
                    if try held._take(turn, includeStutters: false) {
                        inPlace += 1
                        let step = try #require(copy)
                        let outputs = held._said.compactMap(SwiftTLAEngineModels.FairLoopSearch._ownedObservation)
                        #expect(outputs.count == held._said.count)
                        if turn.box == 1 { #expect(step.outputs.isEmpty) }
                        #expect(step.outputs == outputs)
                        let after = Search(owned: held, configuration: machine.settings)
                        #expect(step.successor.snapshot == after.snapshot)
                    } else {
                        #expect(copy == nil)
                        #expect(held._said.isEmpty)
                        #expect(_ownedIdentity(held) == _ownedIdentity(source))
                    }
                    if next == nil { next = copy?.successor }
                }
                guard let next else { break }
                machine = next
            }
            #expect(try machine._liveState.searching == false)
            // The first split takes the request, tries every vertex and the end marker, reads every edge,
            // and completes a walk step for every vertex. Further reductions can only add work.
            #expect(inPlace - before >= 2 + 2 * problem.nodeCount + problem.targets.count, "\(problem)")
        }
        #expect(inPlace > 1_000)
    }

    @Test("A send run on the author's struct takes the steps the checked machine takes")
    func directRunMatchesTheCheckedSteps() throws {
        typealias Machine = _CheckedSubject<FairLoopSearchSelfCheck>
        var generator = SeededGenerator(state: 0xD1_4EC7)
        for _ in 0..<300 {
            let problem = GroupProblem.random(using: &generator, maximumNodes: 7)
            var authored = try Machine(configuredWith: problem.configuration)
            var checked = authored
            var schedule = _TurnOrder()
            var matched = 0
            // Check each live commit against an actual physical successor of the preceding checked value.
            try MachineRun.run(&authored, input: .begin, schedule: &schedule, everyStep: true) { outputs, after in
                var next: Machine?
                _ = try checked.visitVisible(for: matched == 0 ? .begin : nil) { step in
                    guard (matched == 0 ? step.action == .begin : !Machine._isInput(step.action)),
                          step.successor.snapshot == after.snapshot,
                          try step.outputs.map(Machine._liveOutput) == outputs else { return true }
                    next = step.successor
                    return false
                }
                checked = try #require(next, "commit \(matched + 1) of \(problem)")
                matched += 1
            }
            #expect(schedule.execution.inputCommitted && schedule.execution.committed > 0 && matched == schedule.execution.committed + 1, "\(problem)")
            #expect(authored.snapshot == checked.snapshot, "\(problem)")
            #expect(try authored._liveState.answered)
            let more = try checked.visitVisible(for: nil) { _ in false }
            #expect(!more, "\(problem)")
        }
    }

    @Test("A search over 60 states finishes and returns the reference groups")
    func runsOnALargerGraph() throws {
        // Each member call once listed every subset of the states, as candidate inputs and to test a sent group, so
        // 60 states never finished.
        var generator = SeededGenerator(state: 0x60)
        let problem = GroupProblem.random(using: &generator, maximumNodes: 60, minimumNodes: 60)
        let expected = try referenceGroups(problem)
        let composed = try composedFairGroups(problem)
        #expect(composed.fair == expected.fair)
        #expect(composed.rejected == expected.rejected)
    }

    @Test("Every claim holds on small graphs, and the search always finishes", arguments: [
        // Two states that loop, a strong promise on in state 2 and never taken: retry with state 1.
        GroupProblem(edges: [[(2, [false])], [(1, [false])]], strong: [true], enabled: [[false], [true]]),
        // A three-state ring with a tail; a weak promise taken on one edge.
        GroupProblem(edges: [[(2, [false])], [(3, [true])], [(1, [false]), (4, [false])], []], strong: [false],
                     enabled: [[true], [true], [true], [false]]),
        // Two separate loops and a self-loop, two promises.
        GroupProblem(edges: [[(2, [false, false])], [(1, [true, false])], [(3, [false, false])]], strong: [true, false],
                     enabled: [[true, false], [false, true], [true, true]]),
    ])
    fileprivate func checksClaims(_ problem: GroupProblem) throws {
        typealias Search = _CheckedSubject<FairLoopSearchSelfCheck>
        let report = try Search(configuredWith: problem.configuration).checkReport(
            properties: Set(Search.Property.allCases), checkDeadlock: false, maximumStates: 50_000)
        guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); return }
        #expect(reached.temporalResults[.receivesAnswer]?.status == .satisfied)
        print("fair groups: \(problem) -> \(reached.stateCount) states")
    }

    @Test("Giving the judge the whole rejected group again violates the production retry claim")
    func catchesRetryWithTheWholeGroup() throws {
        let rejected: Set<Int> = [1, 2]
        let initial = try _CheckedSubject<SwiftTLAEngineModels.FairLoopSearch>(configuredWith: .init())._systemModel()
        let forged = initial.withRetry(rejected, of: rejected)
        #expect(!forged.retriesShrink)
    }

    @Test("Without fairness the search may stutter forever after the question")
    func finishesNeedsThePromise() throws {
        typealias Search = _CheckedSubject<FairLoopSearchSelfCheck>
        let problem = GroupProblem(edges: [[(2, [false])], [(1, [false])]], strong: [true], enabled: [[false], [true]])
        let report = try CheckRequest<Search>("noPromise", configuration: problem.configuration,
            checking: [.receivesAnswer], deadlock: nil, behavior: .initialAndNext).checkReport(maximumStates: 5_000)
        guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); return }
        #expect(reached.temporalResults[.receivesAnswer]?.status == .violated, "\(report)")
    }
}
