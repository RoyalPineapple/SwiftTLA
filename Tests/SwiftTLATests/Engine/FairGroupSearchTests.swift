@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The fair-group search composed from a splitter and a judge, against what the checker's hand-written
/// `fairComponents` loop returns today on the same numbered graph.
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

    var configuration: SwiftTLAEngineModels.FairGroupSearch.Configuration {
        .init(nodeCount: nodeCount, offsets: offsets, targets: targets, conditionCount: strong.count, strong: strong,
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

/// Today's driver, copied from `LivenessChecker.fairComponents` with states as numbers 1...n in state order.
private func todayFairComponents(_ problem: GroupProblem) throws -> (fair: [Set<Int>], rejected: [Set<Int>]) {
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
    func verdict(on component: Set<Int>) throws -> (SwiftTLA.ComponentPruning.Verdict, Set<Int>) {
        let ordered = component.sorted()
        var nodes: [Int: Int] = [:]
        for (position, state) in ordered.enumerated() { nodes[state] = position + 1 }
        let lists = ordered.map { state in problem.edges[state - 1].filter { component.contains($0.target) } }
        let listed = Array(lists.joined())
        let result = try SwiftTLA.FairComponentVerdict.run(.init(
            nodeCount: ordered.count, offsets: lists.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
            targets: listed.map { nodes[$0.target] ?? 0 }, conditionCount: problem.strong.count, strong: problem.strong,
            takes: Array(listed.map(\.takes).joined()), enabled: Array(ordered.map { problem.enabled[$0 - 1] }.joined())))
        switch result.verdict {
        case .fair: return (.fair, [])
        case .unfair: return (.unfair, [])
        case .reducible: return (.reducible, Set(result.remaining.map { ordered[$0 - 1] }))
        case .undecided: preconditionFailure("undecided")
        }
    }
    var fair: [Set<Int>] = []
    var rejected: [Set<Int>] = []
    var pending = Set(1...problem.nodeCount)
    var frames: [[Set<Int>]] = []
    var engine = try SwiftTLA.ComponentPruning.Machine.makeMachine(configuration: .init(nodeCount: problem.nodeCount))
    while engine.state.phase != .done {
        switch engine.state.phase {
        case .partition:
            let found = try components(in: pending)
            let depth = engine.state.pending.count
            try engine.step(.partitioned(count: found.count))
            if engine.state.pending.count > depth { frames.append(found) }
        case .advance:
            try engine.step(.advance)
            if frames.count > engine.state.pending.count { frames.removeLast() }
        case .component:
            let depth = engine.state.pending.count - 1
            let component = frames[depth][engine.state.position[depth]]
            let (decision, remaining) = try verdict(on: component)
            pending = remaining
            try engine.step(.classify(size: component.count, verdict: decision, remaining: pending.count))
            if engine.state.accepted { fair.append(component) } else { rejected.append(component) }
        case .done: break
        }
    }
    return (fair, rejected)
}

/// The composed search, run as an app would: ask once, then keep its promise to call `judgeNext`.
private func composedFairGroups(_ problem: GroupProblem) throws -> (fair: [Set<Int>], rejected: [Set<Int>], steps: Int) {
    var machine = try SwiftTLAEngineModels.FairGroupSearch.Machine.makeMachine(configuration: problem.configuration)
    try machine.send(.findFairGroups)
    var steps = 1
    while try machine._liveState.phase != .done {
        try machine.send(.judgeNext)
        steps += 1
    }
    let done = try machine._liveState
    return (done.fair, done.rejected, steps)
}

private func configuration<Configuration>(
    _ problem: GroupProblem,
    _ make: (Int, [Int], [Int], Int, [Bool], [Bool], [Bool]) -> Configuration
) -> Configuration {
    make(problem.nodeCount, problem.offsets, problem.targets, problem.strong.count, problem.strong, problem.takes,
         problem.flatEnabled)
}

struct FairGroupSearchTests {
    @Test("The composed search returns today's fair and rejected groups, in the same order")
    func matchesTodaysDriver() throws {
        var generator = SeededGenerator(state: 0xFA1_6E0)
        var withRejected = 0
        var longest = 0
        for _ in 0..<1_500 {
            let problem = GroupProblem.random(using: &generator)
            let today = try todayFairComponents(problem)
            let composed = try composedFairGroups(problem)
            #expect(composed.fair == today.fair, "\(problem)")
            #expect(composed.rejected == today.rejected, "\(problem)")
            if !today.rejected.isEmpty { withRejected += 1 }
            longest = max(longest, composed.steps)
        }
        print("fair groups: 1500 graphs compared; \(withRejected) with rejected groups; longest run \(longest) steps")
        #expect(withRejected > 100)
    }

    @Test("Every member turn taken in place gives the state and requests that the checked step gives")
    func inPlaceTurnsMatchTheirCopies() throws {
        var generator = SeededGenerator(state: 0x1A_57)
        var inPlace = 0
        for _ in 0..<80 {
            let problem = GroupProblem.random(using: &generator, maximumNodes: 6)
            var machine = try SwiftTLAEngineModels.FairGroupSearch.Machine.makeMachine(configuration: problem.configuration)
            var input: SwiftTLAEngineModels.FairGroupSearch.Machine.Action? = .findFairGroups
            while let action = input {
                machine = try #require(machine._liveInputOutcomes(action).first).machine
                // Every state of the run: each inside step on a copy, and the same step in place on another copy.
                while true {
                    for number in 1..<machine.layout.count + 1 {
                        let copies = try machine._liveInsideOutcomes(number)
                        var held = machine
                        switch try held._liveTakeInPlace(number) {
                        case true?:
                            inPlace += 1
                            #expect(copies.count == 1)
                            #expect(copies.first?.requests.isEmpty == true)
                            #expect(copies.first?.machine.snapshot == held.snapshot)
                        case false?:
                            // Refused, or stuttered: no checked step moves.
                            #expect(copies.allSatisfy { $0.requests.isEmpty && $0.machine.snapshot == machine.snapshot })
                            #expect(held.snapshot == machine.snapshot)
                        case nil:
                            break
                        }
                    }
                    guard let next = try (1..<machine.layout.count + 1).lazy
                        .compactMap({ try machine._liveInsideOutcomes($0).first }).first else { break }
                    machine = next.machine
                }
                input = try machine._liveState.phase == .done ? nil : .judgeNext
            }
        }
        // The splitter's walk and the judge's turns run in place; a run that never took one would prove nothing.
        #expect(inPlace > 1_000)
    }

    @Test("A send run on the author's struct takes the steps the checked machine takes")
    func directRunMatchesTheCheckedSteps() throws {
        typealias Machine = SwiftTLAEngineModels.FairGroupSearch.Machine
        typealias Delivery = (outputs: [Machine.Output], snapshot: SystemSnapshot)
        /// Runs `action` and the inside steps after it, and lists each step's outputs with the machine after it.
        func run(_ machine: inout Machine, _ action: Machine.Action, holding held: Set<Int>) throws -> (Int, [Delivery]) {
            var committed = 0
            var delivered: [Delivery] = []
            try MachineRun.run(&machine, input: action, committed: &committed, holding: held) { outputs, after in
                delivered.append((outputs, after.snapshot))
            }
            return (committed, delivered)
        }
        var generator = SeededGenerator(state: 0xD1_4EC7)
        var direct = 0
        for _ in 0..<300 {
            let problem = GroupProblem.random(using: &generator, maximumNodes: 7)
            var authored = try Machine.makeMachine(configuration: problem.configuration)
            // Holding a step no member has keeps the run on the system machine, which copies or takes in place
            // exactly what the checker explores.
            var checked = authored
            var input: Machine.Action? = .findFairGroups
            while let action = input {
                var probe = authored
                var ignored = 0
                if try probe._liveRunOnModel(action, everyStep: false, guarded: false, committed: &ignored, deliver: { _, _ in }) {
                    direct += 1
                }
                let ran = try run(&authored, action, holding: [])
                let expected = try run(&checked, action, holding: [Int.max])
                #expect(ran.0 == expected.0, "\(problem)")
                #expect(ran.1.elementsEqual(expected.1) { $0.outputs == $1.outputs && $0.snapshot == $1.snapshot },
                        "\(problem)")
                #expect(authored.snapshot == checked.snapshot, "\(problem)")
                input = try authored._liveState.phase == .done ? nil : .judgeNext
            }
        }
        // Every input of the search runs on the struct; a run that never did would prove nothing.
        #expect(direct > 600)
    }

    @Test("A search over 60 states finishes and returns today's groups")
    func runsOnALargerGraph() throws {
        // Each member call once listed every subset of the states, as candidate inputs and to test a sent group, so
        // 60 states never finished.
        var generator = SeededGenerator(state: 0x60)
        let problem = GroupProblem.random(using: &generator, maximumNodes: 60, minimumNodes: 60)
        let today = try todayFairComponents(problem)
        let composed = try composedFairGroups(problem)
        #expect(composed.fair == today.fair)
        #expect(composed.rejected == today.rejected)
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
        typealias Search = SwiftTLAEngineModels.FairGroupSearch.Machine
        let report = try Search.makeMachine(configuration: problem.configuration).checkReport(
            properties: Set(Search.Property.allCases), checkDeadlock: false, maximumStates: 50_000)
        guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); return }
        #expect(reached.temporalResults[.finishes]?.status == .satisfied)
        print("fair groups: \(problem) -> \(reached.stateCount) states")
    }

    @Test("A planted bug: a judge that retries with the whole group breaks retriesShrink")
    func catchesRetryWithTheWholeGroup() throws {
        typealias Search = MutantFairGroupSearch.Machine
        let problem = GroupProblem(edges: [[(2, [false])], [(1, [false])]], strong: [true], enabled: [[false], [true]])
        let report = try Search.makeMachine(configuration: configuration(problem, Search.Configuration.init)).checkReport(
            properties: Set(Search.Property.allCases), checkDeadlock: false, maximumStates: 5_000)
        guard case .counterexample(let found) = report.outcome else { Issue.record("not caught: \(report)"); return }
        #expect(found.violations.contains(.invariant(.retriesShrink)))
    }

    @Test("A planted bug: without the promise to call judgeNext, finishes fails")
    func finishesNeedsThePromise() throws {
        typealias Search = UnpromisedFairGroupSearch.Machine
        let problem = GroupProblem(edges: [[(2, [false])], [(1, [false])]], strong: [true], enabled: [[false], [true]])
        let report = try Search.makeMachine(configuration: configuration(problem, Search.Configuration.init)).checkReport(
            properties: Set(Search.Property.allCases), checkDeadlock: false, maximumStates: 5_000)
        switch report.outcome {
        case .exhausted(let reached): #expect(reached.temporalResults[.finishes]?.status != .satisfied, "\(report)")
        case .counterexample: Issue.record("an invariant failed, not finishes: \(report)")
        case .incomplete: Issue.record("incomplete: \(report)")
        }
    }
}
