import PortTestScope
import PortRegistry
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamPorts
import UpstreamParity

@Suite(PublishedPortsScope())
struct AbstractGraphCorpusCheckingTests {
    private typealias Machine = AbstractGraphChecker.Machine

    private func registeredGraph7() throws -> CheckRequest<AbstractGraphChecker.Machine> {
        let cases = try modelValidationScenarios(caseID: "tlc-test-mc-reachability")
        try #require(cases.count == 1)
        let run = try #require(cases.first?.scenario as? CheckRequest<AbstractGraphChecker.Machine>)
        let expected = try #require(try AbstractGraphCheckerChecks.upstream.request.initialMachines().first)
        let initial = try #require(try run.initialMachines().first)
        try #require(initial.hasSameConfiguration(as: expected))
        try #require(initial.snapshot == expected.snapshot)
        return run
    }

    @Test("Published Graph 7 has a replayable fair lasso violating its selected Live property")
    func replaysGraph7Lasso() throws {
        let scenario = try registeredGraph7()
        #expect(scenario.checking.properties.contains(.Live))
        #expect(scenario.expectations[.Live] == .violated)

        let starts = try scenario.initialMachines()
        try #require(starts.count == 1)
        let start = try #require(starts.first)
        #expect(try start.assumptionsHold())
        #expect(start.state.s == [1])
        #expect(start.state.c.isEmpty)
        #expect(!Machine.hasActionConstraint)

        // The explored nodes and the new targets after each choice are fixed witness data.
        let batches: [(node: Int, targets: [Int])] = [
            (1, [8, 35]), (35, [3, 20, 41]), (3, [26, 34]), (34, [9]), (9, [49]),
            (49, [13, 22]), (22, [4, 36, 39, 47]), (4, [5, 18, 28, 37, 43]),
            (18, [21, 25]), (21, [])
        ]
        let path = batches.map(\.node)
        var replay = Replay(start: start)
        try replay.append(.initial) { $0.c == [1] && $0.levels == [1: 0] }
        for (depth, batch) in batches.enumerated() {
            let remaining = replay.current.state.s.subtracting([batch.node])
            try replay.append(.explore) { $0.s == remaining }
            let pending = Set(batch.targets.map { AbstractGraphChecker.Pending(
                first: depth + 1, second: $0, third: batch.node) })
            #expect(replay.current.state.successors == pending)
            for target in batch.targets {
                let visited = replay.current.state.c.union([target])
                try replay.append(.each) { $0.c == visited && $0.levels[target] == depth + 1 }
            }
        }
        try #require(replay.machines.count == 34)
        #expect(replay.current.state.done)
        #expect(replay.current.state.counterexample == [21])
        #expect(!replay.current.state.c.contains(50))

        for length in 2...path.count {
            let suffix = Array(path.suffix(length))
            try replay.append(.trace) { $0.counterexample == suffix }
        }
        try #require(replay.machines.count == 43)
        let terminal = replay.current
        #expect(terminal.state.counterexample == path)
        #expect(terminal.state.s == [5, 8, 13, 20, 25, 26, 28, 36, 37, 39, 41, 43, 47])
        #expect(terminal.state.successors.isEmpty)

        // Terminating is enabled at the preceding state too, but cannot take the trace step.
        let beforeTraceEnd = replay.machines[replay.machines.count - 2]
        let unchanged = try #require(try beforeTraceEnd.successor(for: .stop, matching: beforeTraceEnd.snapshot))
        #expect(unchanged.snapshot == beforeTraceEnd.snapshot)
        let wrongEndpoint = try beforeTraceEnd.successor(for: .stop, matching: terminal.snapshot)
        #expect(wrongEndpoint == nil)

        let outgoing = try terminal.successors()
        try #require(outgoing.count == 1)
        let loop = try #require(outgoing.first)
        try #require(loop.action == .stop && loop.machine.snapshot == terminal.snapshot)
        let stopped = try #require(try terminal.successor(for: .stop, matching: terminal.snapshot))
        #expect(stopped.snapshot == terminal.snapshot)

        let fairness = try scenario.fairnessConditions(on: start)
        try #require(fairness.count == 1)
        let next = try #require(fairness.first)
        #expect(next.name == "Next")
        #expect(!next.isStrong)
        #expect(next.changes == nil)
        #expect(next.matches(.stop))
        try #require(replay.actions.allSatisfy(next.matches))
        try #require(Set(replay.machines.map(\.snapshot)).count == replay.machines.count)
        try replay.validateProjections()

        let live = try #require(try start.temporalProperties(checking: scenario.checking.properties)[.Live])
        let last = replay.machines.count - 1
        var transitions = Dictionary(uniqueKeysWithValues: replay.actions.enumerated().map { index, action in
            (index, [GraphEdge(source: index, action: action, target: index + 1)])
        })
        transitions[last] = [.init(source: last, action: loop.action, target: last)]
        let snapshots = replay.machines.map(\.snapshot)
        // This graph contains only the replayed behavior. We use its violating lasso,
        // whose loop has the complete real successor list, without claiming exhaustive exploration.
        let checker = TemporalGraphAdapter<Int, Machine.Action, String>(
            states: Set(snapshots.indices), transitions: transitions, fairness: [(next.name, next.isStrong)],
            matches: { action, _ in next.matches(action) },
            actionOrder: { $0.rawValue < $1.rawValue }, stateOrder: { $0 < $1 })
        let indexed = live.map { predicate -> @Sendable (Int, Int) throws -> Bool in
            { source, target in try predicate(snapshots[source], snapshots[target]) }
        }
        let result = try checker.analyze(indexed, initialStates: [0], renderScope: { $0 })
        #expect(result.status == .violated)
        #expect(result.reason == .violatingFairLasso)
        #expect(result.enabledActions[next.name]?[last] == false)
        let witness = try #require(result.witness)
        #expect(witness.prefix == Array(snapshots.indices))
        #expect(witness.prefixActions == replay.actions.map(Optional.some))
        #expect(witness.cycle == [last, last])
        #expect(witness.cycleActions == [.stop] || witness.cycleActions == [nil])
    }

    @Test("Graph 7 exploration choices keep distinct frontiers and discovery parents")
    func replaysGraph7CountingBlocks() throws {
        let scenario = try registeredGraph7()
        let starts = try scenario.initialMachines()
        try #require(starts.count == 1)
        let start = try #require(starts.first)
        var replay = Replay(start: start)
        try replay.append(.initial) { $0.c == [1] && $0.levels == [1: 0] }
        for node in [1, 35, 3, 34, 9, 49, 22, 4, 8, 42, 13] {
            try replay.exploreAndDrain(node)
        }
        try #require(replay.current.state.c.count == 27)

        func pair(_ first: Int, _ second: Int) -> [[Int]] {
            [[first], [first, second], [second], [second, first]]
        }

        var around18And28: [[Int]] = []
        for middle in [[18, 28], [28, 18]] {
            for before in [[], [37], [43], [37, 43]] {
                for after in [[], [37], [43], [37, 43]] where Set(before).isDisjoint(with: after) {
                    around18And28.append(before + middle + after)
                }
            }
        }
        let around33 = [[33], [33, 36], [33, 39], [33, 36, 39],
                        [36, 33], [36, 33, 39], [39, 33], [39, 33, 36]]
        let around29And14 = [[29, 14], [14, 29]].flatMap { middle in
            [middle, [45] + middle, middle + [45]]
        }
        let removals = [26, 5, 17, 31, 7, 38, 48, 23, 24, 19, 44]
        let blocks: [(orders: [[Int]], discovered: Set<Int>, nextChoices: Set<Int>)] = [
            (pair(20, 41), [16], [47, 27]),
            (pair(47, 27), [17], [10, 12]),
            (pair(10, 12), [31], [18, 28, 37, 43]),
            (around18And28, [6, 21, 25, 32, 33], [33, 36, 39]),
            (around33, [7, 14, 38, 48], [29, 14, 45]),
            (around29And14, [23, 24, 30, 40], [32, 40]),
            (pair(32, 40), [19], [25, 6]),
            (pair(25, 6), [44], Set(removals)),
        ]
        #expect(blocks.map { $0.orders.count } == [4, 4, 4, 18, 8, 6, 4, 4])

        struct FrontierAndParents: Hashable {
            let frontier: Set<Int>
            let parents: Set<AbstractGraphChecker.Edge>
        }

        // Test each block from one shared incoming prefix and carry only its first result onward.
        for block in blocks {
            let incoming = replay
            let expectedDiscovered = incoming.current.state.c.union(block.discovered)
            #expect(incoming.current.state.c.isDisjoint(with: block.discovered))
            var keys: Set<FrontierAndParents> = []
            for (index, order) in block.orders.enumerated() {
                var branch = incoming
                for node in order {
                    try branch.exploreAndDrain(node)
                }
                let state = branch.current.state
                #expect(state.c == expectedDiscovered)
                #expect(state.s == incoming.current.state.s.union(block.discovered).subtracting(order))
                #expect(block.nextChoices.union([16]).isSubset(of: state.s))
                #expect(state.successors.isEmpty)
                let inserted = keys.insert(.init(frontier: state.s, parents: state.tree)).inserted
                #expect(inserted, "Duplicate frontier and parents for order \(order)")
                if index == 0 { replay = branch }
            }
        }

        let beforeRemovals = replay.current.state
        #expect(beforeRemovals.c.count == 45)
        for node in removals {
            var single = replay
            try single.exploreAndDrain(node)
            #expect(single.current.state.s == beforeRemovals.s.subtracting([node]))
            #expect(single.current.state.c == beforeRemovals.c)
            #expect(single.current.state.tree == beforeRemovals.tree)
            #expect(single.current.state.levels == beforeRemovals.levels)
        }
        for node in removals.reversed() {
            try replay.exploreAndDrain(node)
        }
        #expect(replay.current.state.s == beforeRemovals.s.subtracting(removals))
        #expect(replay.current.state.c == beforeRemovals.c)
        #expect(replay.current.state.tree == beforeRemovals.tree)

        try replay.exploreAndDrain(16)
        #expect(replay.current.state.done)
        #expect(replay.current.state.counterexample == [16, 50])
        for node in [20, 35, 1] {
            let expected = [node] + replay.current.state.counterexample
            try replay.append(.trace) { $0.counterexample == expected }
        }
        let terminal = replay.current
        let outgoing = try terminal.successors()
        try #require(outgoing.count == 1)
        #expect(outgoing.first?.action == .stop)
        #expect(outgoing.first?.machine.snapshot == terminal.snapshot)
        try replay.append(.stop) { $0 == terminal.state }

        let fairness = try scenario.fairnessConditions(on: start)
        try #require(fairness.count == 1)
        let next = try #require(fairness.first)
        #expect(next.name == "Next" && !next.isStrong && next.changes == nil)
        #expect(next.matches(.stop))
        #expect(replay.actions.allSatisfy(next.matches))
        try replay.validateProjections()
    }

    private struct Replay {
        private(set) var machines: [Machine]
        private(set) var actions: [Machine.Action] = []
        var current: Machine { machines[machines.count - 1] }

        init(start: Machine) { machines = [start] }

        mutating func append(_ action: Machine.Action, matching predicate: (Machine.State) -> Bool) throws {
            let source = current
            let candidates = try source.successors().filter { $0.action == action && predicate($0.machine.state) }
            try #require(candidates.count == 1)
            let target = try #require(candidates.first).machine.snapshot
            let replayed = try #require(try source.successor(for: action, matching: target))
            try #require(replayed.hasSameConfiguration(as: machines[0]))
            try #require(try replayed.satisfiesStateConstraint())
            machines.append(replayed)
            actions.append(action)
        }

        mutating func exploreAndDrain(_ node: Int) throws {
            let frontier = current.state.s
            try #require(frontier.contains(node))
            let remaining = frontier.subtracting([node])
            try append(.explore) { $0.s == remaining }
            let targets = current.state.successors.map(\.second).sorted()
            for target in targets {
                let visited = current.state.c.union([target])
                try append(.each) { $0.c == visited }
            }
            try #require(current.state.successors.isEmpty)
        }

        func validateProjections() throws {
            for machine in machines {
                let state = machine.state
                let projection = try machine.formalProjection(of: machine.snapshot)
                let expected: [String: TLAValue] = [
                    "S": state.s.tlaValue, "C": state.c.tlaValue, "successors": state.successors.tlaValue,
                    "done": state.done.tlaValue, "T": state.tree.tlaValue,
                    "counterexample": state.counterexample.tlaValue, "L": state.levels.tlaValue
                ]
                #expect(projection.entries.count == expected.count)
                for (field, value) in expected {
                    let token = try #require(TLAStateProjection.Token(validating: field))
                    #expect(projection.value(for: token) == value)
                }
            }
        }
    }
}
