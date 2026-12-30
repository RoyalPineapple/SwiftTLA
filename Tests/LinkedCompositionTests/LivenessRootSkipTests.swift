@_spi(Checking) @testable import SwiftTLA
import Testing

/// The counterexample search passes over a cycle root whose prefix would already be longer than the best
/// counterexample's, because counterexamples rank by prefix length first. If it passed over a root it needed, the
/// counterexample would come back with a longer prefix than the shortest one, or not at all. These tests compute that
/// shortest prefix independently, with a breadth-first search over the edge rows, and require the counterexample to
/// have it, on every graph of three states and a fixed sample of graphs of four.
/// The direct LassoSearch and TemporalJudge probes supply the packets their
/// holders bind. These operations have no standalone input domain.
struct LivenessRootSkipTests {
    @Test("Missing layers cannot erase the single initial state's fair stutter")
    func reusedInitialLayer() throws {
        let graph = StateGraph(count: 1, offsets: [0, 0], targets: [], initial: [1])
        let input = TemporalGraph(graph: graph, fairness: Fairness(strong: [], takes: [], enabled: []),
                                  stateRanks: [1], actionRanks: [0])
        let region = LassoRegion(first: [true], via: [], second: [true], visit: [], allowed: [], stutter: [true])
        func request(_ ends: [Int]) -> _CheckedSubject<LassoSearch>.Action {
            .reuse(input: input, groups: [[1]], region: region, queue: [1], ends: ends, parent: [0], via: [0])
        }
        var machine = try _CheckedSubject<LassoSearch>(configuredWith: .init())
        // The graph is supplied by the owning judge. The same well-formed
        // packet must still be refused at the standalone public boundary.
        let original = machine
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: RefusalReasons.unexplained)) {
            try machine.send(request([1]))
        }
        #expect(machine == original)

        // A bound input still executes the authored layer guards.
        var malformed = 0
        try machine.visitLive(request([]), inputOnly: true, admitted: true) { _ in malformed += 1; return true }
        #expect(malformed == 0)
        var offered = 0
        try machine.visitLive(request([1]), inputOnly: true, admitted: true) { _ in offered += 1; return true }
        #expect(offered == 1)
        var replies: [LassoSearch.Output] = []
        try MachineRun.run(&machine, input: request([1]), guarded: false, admitted: true) { outputs, _ in
            replies.append(contentsOf: outputs)
        }
        #expect(replies == [.answer(trace: Trace(path: [1], loop: [1], edges: [0]))])
    }

    @Test("A borrowed reach starts at this root and strictly partitions its queue")
    func reusedLayerShape() throws {
        let graph = StateGraph(count: 4, offsets: [0, 1, 2, 3, 3], targets: [2, 3, 4], initial: [1])
        let input = TemporalGraph(graph: graph, fairness: Fairness(strong: [], takes: [], enabled: []),
                                  stateRanks: [1, 2, 3, 4], actionRanks: [0, 1, 2, 3])
        let all = [true, true, true, true]
        let region = LassoRegion(first: all, via: [], second: all, visit: [], allowed: [true, true, true], stutter: all)
        let machine = try _CheckedSubject<LassoSearch>(configuredWith: .init())
        func admitted(_ ends: [Int], queue: [Int] = [1, 2, 3, 4], parent: [Int] = [0, 1, 2, 3],
                      via: [Int] = [0, 1, 2, 3]) throws -> Bool {
            let action = _CheckedSubject<LassoSearch>.Action.reuse(input: input, groups: [[4]], region: region,
                                                             queue: queue, ends: ends, parent: parent, via: via)
            var offered = 0
            try machine.visitLive(action, inputOnly: true, admitted: true) { _ in offered += 1; return true }
            try #require(offered <= 1)
            return offered == 1
        }
        let layers = [1, 2, 3, 4]
        #expect(try admitted(layers))
        #expect(try !admitted([2, 3, 4]))
        #expect(try !admitted([1, 2, 3]))
        #expect(try !admitted([1, 2, 5]))
        #expect(try !admitted([1, 2, 2, 4]))
        #expect(try !admitted([1, 3, 2, 4]))
        #expect(try !admitted(layers, queue: [2, 1, 3, 4]))
        #expect(try !admitted(layers, parent: []))
        #expect(try !admitted(layers, via: []))
        #expect(try !admitted(layers, parent: [1, 1, 2, 3]))
        #expect(try !admitted(layers, via: [1, 1, 2, 3]))
    }

    @Test("The first fair layer keeps every tie, its whole cycle and the first equal-ranked move", arguments: [false, true])
    func transientStart(shortLoop: Bool) throws {
        // The loop through 2 needs 4. Moves 1 and 2 share their rank and endpoint.
        // When the promise is off at 3 its implicit stutter beats the longer loop.
        // The deeper group through 5 is first in discovery order.
        let graph = StateGraph(count: 5, offsets: [0, 3, 4, 5, 6, 7], targets: [2, 2, 3, 4, 5, 2, 5], initial: [1])
        let all = Array(repeating: true, count: graph.count)
        let moves = Array(repeating: true, count: graph.targets.count)
        let fairness = Fairness(strong: [false], takes: [true, true, true, true, !shortLoop, true, true],
                                enabled: [true, true, !shortLoop, true, true])
        let input = TemporalGraph(graph: graph, fairness: fairness, stateRanks: [1, 2, 3, 4, 5],
                                  actionRanks: [9, 1, 1, 2, 3, 4, 5, 6])
        let region = LassoRegion(first: all, via: [], second: all, visit: [], allowed: moves, stutter: all)
        let groups: [Set<Int>] = shortLoop ? [[5], [2, 4], [3]] : [[5], [2, 4]]
        let question = _CheckedSubject<LassoSearch>.Action.find(input: input, groups: groups, region: region)
        var machine = try _CheckedSubject<LassoSearch>(configuredWith: .init())
        var replies: [LassoSearch.Output] = []
        try MachineRun.run(&machine, input: question, guarded: false, admitted: true) { outputs, _ in
            replies.append(contentsOf: outputs)
        }
        let answer = try machine._systemModelForStep()
        let expected = shortLoop ? Trace(path: [1, 3], loop: [3], edges: [3, 0])
            : Trace(path: [1, 2], loop: [4, 2], edges: [1, 4, 6])
        #expect(replies == [.answer(trace: expected)])
        #expect(answer.groups == Array(groups.dropFirst()))
        #expect(answer.roots == [shortLoop ? 3 : 2])
    }

    private func search(_ input: TemporalGraph, groups: [Set<Int>], region: LassoRegion) throws -> LassoSearch {
        var machine = try _CheckedSubject<LassoSearch>(configuredWith: .init())
        var replies: [LassoSearch.Output] = []
        let question = _CheckedSubject<LassoSearch>.Action.find(input: input, groups: groups, region: region)
        try MachineRun.run(&machine, input: question, guarded: false, admitted: true) { outputs, _ in
            replies.append(contentsOf: outputs)
        }
        let answer = try machine._systemModelForStep()
        #expect(replies == [.answer(trace: answer.best)])
        return answer
    }

    /// One-based physical states distinguish ticket and sandwich arrivals.
    /// The empty line has no fair bad singleton when serve is promised.
    @Test("A ticket before service ties only the first order")
    func ticketCounter() throws {
        let n = 8
        var waiting = [0]
        var offsets = [0]
        var targets: [Int] = []
        var serves: [Bool] = []
        // For each ticket count t there are t arrivals of each kind.
        // Tickets have served counts 0...t-1 and sandwiches 1...t.
        func row(_ sold: Int, _ served: Int) {
            if sold < n {
                targets.append(2 + sold * (sold + 1) + served)
                serves.append(false)
            }
            if served < sold {
                targets.append(2 + sold * sold + served)
                serves.append(true)
            }
            offsets.append(targets.count)
        }
        row(0, 0)
        for t in 1...n {
            for s in 0..<t {
                waiting.append(t - s)
                row(t, s)
            }
            for s in 1...t {
                waiting.append(t - s)
                row(t, s)
            }
        }
        let count = waiting.count
        let graph = StateGraph(count: count, offsets: offsets, targets: targets, initial: [1])
        let ranks = [9] + serves.map { $0 ? 2 : 1 }
        let empty = waiting.map { $0 == 0 }
        let weak = Fairness(strong: [false], takes: serves, enabled: waiting.map { $0 > 0 })
        let free = Fairness(strong: [], takes: [], enabled: [])
        func judge(_ kind: TemporalKind, _ fairness: Fairness) throws -> TemporalJudge {
            let input = TemporalGraph(graph: graph, fairness: fairness, stateRanks: Array(1...count), actionRanks: ranks)
            var machine = try _CheckedSubject<TemporalJudge>(configuredWith: .init())
            var schedule = _TurnOrder(guarded: false)
            let clause = TemporalClause(kind: kind, children: 0)
            let query = _CheckedSubject<TemporalJudge>.Action.judge(input: input, formula: [clause],
                                                           safetyPrefixes: true, fairnessAvailable: true)
            var replies: [TemporalJudge.Output] = []
            try MachineRun.run(&machine, input: query, schedule: &schedule, admitted: true) { outputs, _ in
                replies.append(contentsOf: outputs)
            }
            let first = schedule.execution.committed + 1
            try #require(replies == [.evaluate(index: 1, on: StateSet(members: Array(repeating: true, count: count)), safety: true)])
            replies.removeAll()
            let node = TemporalNode(kind: kind, children: 0, states: empty, moves: [], trigger: [])
            let reply = _CheckedSubject<TemporalJudge>.Action.evaluated(node: node)
            try MachineRun.run(&machine, input: reply, schedule: &schedule, admitted: true) { outputs, _ in
                replies.append(contentsOf: outputs)
            }
            let answer = try machine._systemModelForStep()
            #expect(replies == [.answer(result: answer.result)])
            #expect(first + schedule.execution.committed + 1 < 50 * count)
            return answer
        }
        let order = try judge(.alwaysEventually, free)
        #expect(order.result.status == .violated)
        #expect(order.result.trace == Trace(path: [1, 2], loop: [2], edges: [1, 0]))
        #expect(order.result.fair.count == n * n)
        #expect(order.lassos.groups == [[2]])
        #expect(order.lassos.roots == [2])
        #expect(order.lassos.paths.queue == order.paths.queue)
        #expect(order.lassos.paths.ends == order.paths.ends)
        let serving = try judge(.alwaysEventually, weak)
        #expect(serving.result.status == .satisfied)
        #expect(serving.result.fair.isEmpty)
        let home = try judge(.eventuallyAlways, weak)
        #expect(home.result.status == .satisfied)
        #expect(home.result.fair.count == n + 1)
        #expect(home.lassos.offsets == [0])
    }

    @Test("Only member rows take a turn, with sparse IDs, parallel moves and a later fair edge")
    func sparseCycleRows() throws {
        // Only 3 is a tied root. It needs the deeper row at 7 and move 4,
        // the second parallel occurrence. Move 2 exits the group.
        let graph = StateGraph(count: 9, offsets: [0, 1, 1, 4, 4, 4, 4, 5, 5, 5],
                               targets: [3, 5, 7, 7, 3], initial: [1])
        let all = Array(repeating: true, count: graph.count)
        let enabled = [false, false, true, false, false, false, true, false, false]
        let fairness = Fairness(strong: [false], takes: [false, false, false, true, false], enabled: enabled)
        let input = TemporalGraph(graph: graph, fairness: fairness, stateRanks: Array(1...graph.count),
                                  actionRanks: [9, 1, 2, 3, 3, 4])
        let region = LassoRegion(first: all, via: [], second: all, visit: [],
                                 allowed: Array(repeating: true, count: graph.targets.count), stutter: all)
        let question = _CheckedSubject<LassoSearch>.Action.find(input: input, groups: [[3, 7]], region: region)
        var machine = try _CheckedSubject<LassoSearch>(configuredWith: .init())
        var steps = 0
        var rows = 0
        var replies: [LassoSearch.Output] = []
        try MachineRun.run(&machine, input: question, guarded: false, admitted: true, everyStep: true) { outputs, after in
            steps += 1
            let model = try after._systemModelForStep()
            if model.phase == .row { rows += 1 }
            replies.append(contentsOf: outputs)
        }
        try #require(steps > 0)
        #expect(rows == 2)
        #expect(replies == [.answer(trace: Trace(path: [1, 3], loop: [7, 3], edges: [1, 4, 5]))])
        let answer = try machine._systemModelForStep()
        #expect(answer.roots == [3])
        #expect(answer.offsets == [0, 0, 0, 3, 3, 3, 3, 5, 5, 5])
        #expect(answer.moves == [3, 4, 0, 5, 0])
        #expect(answer.targets == [7, 7, 3, 3, 7])
        #expect(answer.takes == [false, true, false, false, false])
    }

    @Test("A group outside a visit obligation needs no graph-wide mask or loop rows")
    func absentRequiredMember() throws {
        let graph = StateGraph(count: 3, offsets: [0, 1, 2, 2], targets: [2, 3], initial: [1])
        let all = [true, true, true]
        let input = TemporalGraph(graph: graph, fairness: Fairness(strong: [], takes: [], enabled: []),
                                  stateRanks: [1, 2, 3], actionRanks: [9, 1, 2])
        let region = LassoRegion(first: all, via: [], second: all, visit: [false, false, true],
                                 allowed: [true, true], stutter: all)
        let answer = try search(input, groups: [[2], [1]], region: region)
        #expect(answer.best == Trace(path: [], loop: [], edges: []))
        #expect(answer.required.isEmpty)
        #expect(answer.offsets == [0])
        #expect(answer.nearest.isEmpty)
    }

    @Test("The eight Ranked.tla witnesses retain physical moves, including duplicates and stutter", arguments: 1...8)
    func ranked(_ number: Int) throws {
        // CSR groups the numbered occurrences by source. Keep a separate key back to Ranked.G.
        let slots = [1, 2, 7, 3, 8, 5, 4, 6]
        let graph = StateGraph(count: 4, offsets: [0, 3, 5, 6, 8], targets: [2, 3, 2, 4, 4, 3, 2, 4], initial: [1])
        let all: Set<Int> = [1, 2, 3, 4]
        let enabled: [Set<Int>] = [all, all, [1], all, [1, 2], [1, 2], all, []]
        let taken: [Set<Int>] = [[6], [3, 5, 8], [1, 2], [3, 8], [1], [1], [], []]
        let groups: [[Set<Int>]] = [[[2, 4]], [[2, 4], [3]], [[3], [2]], [[2, 4]], [[4]], [[2, 4]], [], [[1], [2, 4], [3]]]
        let pinned = [
            Trace(path: [1, 2], loop: [4, 4, 2], edges: [1, 8, 6, 4]),
            Trace(path: [1, 3], loop: [3], edges: [2, 5]),
            Trace(path: [1, 3], loop: [3], edges: [2, 5]),
            Trace(path: [1, 2], loop: [4, 2], edges: [1, 8, 4]),
            Trace(path: [1, 2, 4], loop: [4], edges: [1, 3, 6]),
            Trace(path: [1, 2], loop: [4, 2], edges: [1, 8, 4]),
            Trace(path: [], loop: [], edges: []),
            Trace(path: [1], loop: [1], edges: [0]),
        ]
        let index = number - 1
        let fairness = Fairness(strong: [number == 4 || number == 5], takes: slots.map { taken[index].contains($0) },
                                enabled: (1...4).map { enabled[index].contains($0) })
        let input = TemporalGraph(graph: graph, fairness: fairness, stateRanks: number == 3 ? [1, 2, 2, 4] : [1, 2, 3, 4],
                                  actionRanks: [9] + slots.map { $0 == 8 ? 0 : $0 })
        let states = Array(repeating: true, count: graph.count)
        let region = LassoRegion(first: states, via: [], second: states, visit: [],
                                 allowed: Array(repeating: true, count: slots.count), stutter: states)
        let answer = try search(input, groups: groups[index], region: region)
        let physical = try answer.best.edges.map { edge -> Int in
            guard edge != 0 else { return 0 }
            return try #require(slots.indices.contains(edge - 1) ? slots[edge - 1] : nil)
        }
        #expect(Trace(path: answer.best.path, loop: answer.best.loop, edges: physical) == pinned[index])
    }

    @Test("Finish both parents of a tied layer, keep the diamond's first prefix and the judge's group order")
    func lateTie() throws {
        // 2 discovers 5 twice before 3 discovers 4 and 5. Both fair groups need a deeper row.
        let graph = StateGraph(count: 8, offsets: [0, 2, 4, 6, 7, 8, 9, 11, 12],
                               targets: [2, 3, 5, 5, 4, 5, 6, 7, 4, 5, 8, 8], initial: [1])
        let states = Array(repeating: true, count: graph.count)
        let moves = Array(repeating: true, count: graph.targets.count)
        let fairness = Fairness(strong: [false], takes: moves, enabled: states)
        let region = LassoRegion(first: states, via: [], second: states, visit: [], allowed: moves, stutter: states)
        func question(_ start: Int) -> TemporalGraph {
            let scoped = StateGraph(count: graph.count, offsets: graph.offsets, targets: graph.targets, initial: [start])
            return TemporalGraph(graph: scoped, fairness: fairness, stateRanks: [1, 2, 2, 3, 3, 4, 4, 5],
                                 actionRanks: [9, 3, 4, 2, 2, 6, 1, 1, 2, 1, 2, 1, 1])
        }
        let answer = try search(question(1), groups: [[8], [4, 6], [5, 7]], region: region)
        #expect(answer.paths.ends == [1, 3, 5])
        #expect(answer.paths.queue == [1, 2, 3, 5, 4])
        #expect(answer.paths.head == 3)
        #expect(answer.groups == [[4, 6], [5, 7]])
        #expect(answer.best == Trace(path: [1, 3, 4], loop: [6, 4], edges: [2, 5, 7, 9]))
        let flipped = try search(question(1), groups: [[5, 7], [4, 6]], region: region)
        #expect(flipped.best == Trace(path: [1, 2, 5], loop: [7, 5], edges: [1, 3, 8, 10]))
        let suffix = try search(question(7), groups: [[4, 6], [5, 7]], region: region)
        #expect(suffix.best == Trace(path: [7], loop: [5, 7], edges: [10, 8]))
        let absent = try search(question(8), groups: [[4, 6], [5, 7]], region: region)
        #expect(absent.best == Trace(path: [], loop: [], edges: []))
    }

    @Test("All 12,288 Nearest.tla graph, start and eligibility questions retain every physical prefix")
    func arbitraryEligibility() throws {
        // With three vertices a shortest simple path uses at most two moves.
        // List those occurrences directly in slot order, independent of discovery data.
        let all = [true, true, true]
        let fairness = Fairness(strong: [], takes: [], enabled: [])
        var questions = 0
        for mask in 0..<512 {
            let rows = Graph(count: 3, edges: mask).rows
            let targets = rows.flatMap { row in row.map { $0 + 1 } }
            let offsets = [0, rows[0].count, rows[0].count + rows[1].count, targets.count]
            let region = LassoRegion(first: all, via: [], second: all, visit: [],
                                     allowed: Array(repeating: true, count: targets.count), stutter: all)
            for source in 1...3 {
                let graph = StateGraph(count: 3, offsets: offsets, targets: targets, initial: [source])
                let input = TemporalGraph(graph: graph, fairness: fairness, stateRanks: [1, 1, 1],
                                          actionRanks: [2] + Array(repeating: 1, count: targets.count))
                var prefixes: [Int: [Int]] = [source: []]
                let first = offsets[source - 1]..<offsets[source]
                for i in first where targets[i] != source { prefixes[targets[i]] = [i + 1] }
                for i in first {
                    let middle = targets[i]
                    for j in offsets[middle - 1]..<offsets[middle] where prefixes[targets[j]] == nil {
                        prefixes[targets[j]] = [i + 1, j + 1]
                    }
                }
                for choices in 0..<8 {
                    // Every supplied singleton has a fair implicit stutter. Keep input order
                    // against queue order; equal state ranks must not delegate this tie to actions.
                    let order = [3, 2, 1].filter { state in choices & (1 << (state - 1)) != 0 }
                    let groups = order.map { Set([$0]) }
                    let result = try search(input, groups: groups, region: region)
                    let length = order.compactMap { prefixes[$0]?.count }.min()
                    let tied = order.filter { state in length != nil && prefixes[state]?.count == length }
                    var expected = Trace(path: [], loop: [], edges: [])
                    if let root = tied.first, let slots = prefixes[root] {
                        let named = (offsets[root - 1]..<offsets[root]).first { targets[$0] == root }
                        let closing = named.map { $0 + 1 } ?? 0
                        expected = Trace(path: [source] + slots.map { targets[$0 - 1] }, loop: [root], edges: slots + [closing])
                    }
                    guard result.nearest == Set(tied), result.groups == tied.map({ Set([$0]) }), result.best == expected else {
                        Issue.record("mask \(mask), start \(source), eligible \(choices), expected \(expected), got \(result.best)")
                        return
                    }
                    questions += 1
                }
            }
        }
        #expect(questions == 12_288)
    }

    @Test("A tied pair in one fair group competes in root order, even against queue and action ranks")
    func intraGroupTie() throws {
        let graph = StateGraph(count: 3, offsets: [0, 2, 3, 4], targets: [3, 2, 3, 2], initial: [1])
        let all = [true, true, true]
        let input = TemporalGraph(graph: graph, fairness: Fairness(strong: [], takes: [], enabled: []),
                                  stateRanks: [1, 2, 2], actionRanks: [8, 1, 7, 3, 4])
        let region = LassoRegion(first: all, via: [], second: all, visit: [], allowed: [true, true, true, true], stutter: all)
        let answer = try search(input, groups: [[2, 3]], region: region)
        #expect(answer.paths.queue == [1, 3, 2])
        #expect(answer.roots == [2, 3])
        #expect(answer.best == Trace(path: [1, 2], loop: [2], edges: [2, 0]))
    }

    @Test("A new destination mask, state filter or occurrence order never inherits previous slots")
    func physicalPrefixScope() throws {
        let all = [true, true, true, true]
        let original = StateGraph(count: 4, offsets: [0, 3, 4, 5, 5], targets: [2, 2, 3, 4, 4], initial: [1])
        let reordered = StateGraph(count: 4, offsets: original.offsets, targets: [3, 2, 2, 4, 4], initial: [1])
        var machine = try PathSearch(configuredWith: .init())
        let start = StateSet(members: [true, false, false, false])
        let full = PathSearch.Action.reach(graph: original, from: start, within: StateSet(members: all))
        var reached: [PathSearch.Output] = []
        try MachineRun.run(&machine, input: full, guarded: false) { outputs, _ in
            reached.append(contentsOf: outputs)
        }
        #expect(reached == [.reached(states: StateSet(members: all))])
        func ask(_ graph: StateGraph, within: [Bool] = [true, true, true, true], slots: Set<Int>) throws -> [PathSearch.Output] {
            let goal = StateSet(members: [false, false, false, true])
            let query = PathSearch.Action.find(graph: graph, from: start, to: goal,
                                                       within: StateSet(members: within), keeping: (1...5).map { slots.contains($0) })
            var replies: [PathSearch.Output] = []
            try MachineRun.run(&machine, input: query, guarded: false) { outputs, _ in
                replies.append(contentsOf: outputs)
            }
            return replies
        }
        let every = Set(1...5)
        #expect(try ask(original, slots: every) == [.path(trace: Trace(path: [1, 2, 4], loop: [], edges: [1, 4]))])
        #expect(try ask(original, slots: [2, 3, 4, 5]) == [.path(trace: Trace(path: [1, 2, 4], loop: [], edges: [2, 4]))])
        #expect(try ask(reordered, slots: every) == [.path(trace: Trace(path: [1, 3, 4], loop: [], edges: [1, 5]))])
        let throughThree = try ask(original, within: [true, false, true, true], slots: every)
        #expect(throughThree == [.path(trace: Trace(path: [1, 3, 4], loop: [], edges: [3, 5]))])
        #expect(try ask(original, slots: []) == [.unreachable])
    }

    @Test("Filtered loop rows retain the second physical occurrence even when endpoints coincide")
    func narrowedCycleScope() throws {
        let graph = StateGraph(count: 2, offsets: [0, 1, 3], targets: [2, 2, 2], initial: [1])
        let all = [true, true]
        let input = TemporalGraph(graph: graph, fairness: Fairness(strong: [], takes: [], enabled: []),
                                  stateRanks: [1, 2], actionRanks: [9, 1, 2, 3])
        let region = LassoRegion(first: all, via: [], second: all, visit: [], allowed: [true, false, true], stutter: all)
        let result = try search(input, groups: [[2]], region: region)
        #expect(result.nearest.isEmpty)
        #expect(result.best == Trace(path: [1, 2], loop: [2], edges: [1, 3]))
    }

    @Test("Safety ranks complete physical prefixes by length, then original source order")
    func safetyPrefixOrder() throws {
        func judge(_ graph: StateGraph, states: [Bool], moves: [Bool], expected: Trace) throws {
            let input = TemporalGraph(graph: graph, fairness: Fairness(strong: [], takes: [], enabled: []),
                                      stateRanks: Array(1...graph.count), actionRanks: Array(0...graph.targets.count))
            let clause = TemporalClause(kind: .always, children: 0)
            let question = _CheckedSubject<TemporalJudge>.Action.judge(input: input, formula: [clause],
                                                              safetyPrefixes: true, fairnessAvailable: true)
            var machine = try _CheckedSubject<TemporalJudge>(configuredWith: .init())
            var replies: [TemporalJudge.Output] = []
            try MachineRun.run(&machine, input: question, guarded: false, admitted: true) { outputs, _ in
                replies.append(contentsOf: outputs)
            }
            let scope = StateSet(members: Array(repeating: true, count: graph.count))
            try #require(replies == [.evaluate(index: 1, on: scope, safety: true)])
            replies.removeAll()
            let node = TemporalNode(kind: .always, children: 0, states: states, moves: moves, trigger: [])
            let reply = _CheckedSubject<TemporalJudge>.Action.evaluated(node: node)
            try MachineRun.run(&machine, input: reply, guarded: false, admitted: true) { outputs, _ in
                replies.append(contentsOf: outputs)
            }
            let answer = try machine._systemModelForStep()
            #expect(replies == [.answer(result: answer.result)])
            #expect(answer.result.status == .violated)
            #expect(answer.result.trace == expected)
            #expect(!answer.result.reportsFairness)
            // Reach completed before the predicate question. Writing one or
            // several prefixes must retain that same complete discovery table.
            #expect(answer.paths.head == graph.count)
            #expect(answer.paths.queue.count == graph.count)
        }

        // Root 3's first move fails, but equally short state 1 is judged first.
        try judge(StateGraph(count: 3, offsets: [0, 0, 0, 2], targets: [2, 1], initial: [3]),
                  states: [false, true, true], moves: [false, true],
                  expected: Trace(path: [3, 1], loop: [], edges: [2]))
        // Conversely a bad edge of 1 precedes a bad state at 3 at the same length.
        try judge(StateGraph(count: 3, offsets: [0, 2, 2, 2], targets: [2, 3], initial: [1]),
                  states: [true, true, false], moves: [false, true],
                  expected: Trace(path: [1, 2], loop: [], edges: [1]))
        // Preserve the first parent occurrence and the first bad occurrence independently.
        try judge(StateGraph(count: 3, offsets: [0, 2, 4, 4], targets: [2, 2, 3, 3], initial: [1]),
                  states: [true, true, true], moves: [true, true, false, false],
                  expected: Trace(path: [1, 2, 3], loop: [], edges: [1, 3]))
        // Both children fail. State 3 is discovered first, but 2 is scanned first.
        try judge(StateGraph(count: 3, offsets: [0, 2, 2, 2], targets: [3, 2], initial: [1]),
                  states: [true, false, false], moves: [true, true],
                  expected: Trace(path: [1, 2], loop: [], edges: [2]))
        // Source 1's first bad edge needs two moves to reach its source. Source
        // 4's last edge is a shorter disproof, despite being the last one scanned.
        try judge(StateGraph(count: 4, offsets: [0, 1, 1, 2, 4], targets: [2, 1, 3, 2], initial: [4]),
                  states: [true, true, true, true], moves: [false, true, true, false],
                  expected: Trace(path: [4, 2], loop: [], edges: [4]))
    }

    @Test("A safety rejection at every noninitial row expands each reachable row just once")
    func safetyPrefixRows() throws {
        let count = 32
        let graph = StateGraph(count: count, offsets: [0] + Array((count - 1)...(2 * count - 2)),
                               targets: Array(2...count) + Array(2...count), initial: [1])
        let input = TemporalGraph(graph: graph, fairness: Fairness(strong: [], takes: [], enabled: []),
                                  stateRanks: Array(1...count), actionRanks: Array(0...graph.targets.count))
        let clause = TemporalClause(kind: .always, children: 0)
        let query = _CheckedSubject<TemporalJudge>.Action.judge(input: input, formula: [clause],
                                                       safetyPrefixes: true, fairnessAvailable: true)
        let all = Array(repeating: true, count: count)
        var machine = try _CheckedSubject<TemporalJudge>(configuredWith: .init())
        var steps = 0
        var replies: [TemporalJudge.Output] = []
        var rows = 0
        var prior = 0
        func send(_ action: _CheckedSubject<TemporalJudge>.Action) throws {
            let before = steps
            try MachineRun.run(&machine, input: action, guarded: false, admitted: true, everyStep: true) { outputs, after in
                steps += 1
                let model = try after._systemModelForStep()
                let head = model.paths.head
                if head > prior { rows += head - prior }
                prior = head
                replies.append(contentsOf: outputs)
            }
            try #require(steps > before)
        }
        try send(query)
        try #require(replies == [.evaluate(index: 1, on: StateSet(members: all), safety: true)])
        #expect(rows == count)
        replies.removeAll()
        let moves = Array(repeating: true, count: count - 1) + Array(repeating: false, count: count - 1)
        let node = TemporalNode(kind: .always, children: 0, states: all, moves: moves, trigger: [])
        try send(.evaluated(node: node))
        let answer = try machine._systemModelForStep()
        #expect(replies == [.answer(result: answer.result)])
        #expect(answer.result.status == .violated)
        #expect(answer.result.trace == Trace(path: [1, 2, 2], loop: [], edges: [1, count]))
        #expect(rows == count)
    }

    @Test("Reuse reach for an unrestricted recurrence; start a violating move’s suffix at its actual target")
    func reachScope() throws {
        // Reaching 2 through occurrence 1 discovers 3 beyond the nearest layer.
        // The second, parallel occurrence is the only offending move of the safety leaf.
        let graph = StateGraph(count: 3, offsets: [0, 2, 3, 3], targets: [2, 2, 3], initial: [1])
        let input = TemporalGraph(graph: graph, fairness: Fairness(strong: [], takes: [], enabled: []),
                                  stateRanks: [1, 2, 3], actionRanks: [9, 1, 1, 2])
        var machine = try _CheckedSubject<TemporalJudge>(configuredWith: .init())
        func judge(_ kind: TemporalKind, available: Bool = true) throws -> TemporalJudge {
            let clause = TemporalClause(kind: kind, children: 0)
            let query = _CheckedSubject<TemporalJudge>.Action.judge(input: input, formula: [clause],
                                                           safetyPrefixes: false, fairnessAvailable: available)
            var replies: [TemporalJudge.Output] = []
            try MachineRun.run(&machine, input: query, guarded: false, admitted: true) { outputs, _ in
                replies.append(contentsOf: outputs)
            }
            if available {
                let states = kind == .always ? [true, true, true] : [true, false, true]
                let node = TemporalNode(kind: kind, children: 0, states: states, moves: [true, false, true], trigger: [])
                try #require(replies.count == 1)
                #expect(replies == [.evaluate(index: 1, on: StateSet(members: [true, true, true]), safety: false)])
                replies.removeAll()
                let reply = _CheckedSubject<TemporalJudge>.Action.evaluated(node: node)
                try MachineRun.run(&machine, input: reply, guarded: false, admitted: true) { outputs, _ in
                    replies.append(contentsOf: outputs)
                }
            }
            let model = try machine._systemModelForStep()
            #expect(replies == [.answer(result: model.result)])
            return model
        }
        let exact = try judge(.alwaysEventually)
        #expect(exact.result.status == .violated)
        #expect(exact.result.trace == Trace(path: [1, 2], loop: [2], edges: [1, 0]))
        #expect(exact.lassos.paths.queue == [1, 2, 3])
        #expect(exact.lassos.paths.ends == [1, 2, 3])
        #expect(exact.lassos.paths.parent == [0, 1, 2])
        #expect(exact.lassos.paths.via == [0, 1, 3])
        let suffix = try judge(.always)
        #expect(suffix.result.trace == Trace(path: [1, 2], loop: [2], edges: [2, 0]))
        #expect(suffix.lassos.paths.from == [2])
        #expect(suffix.lassos.paths.queue == [2])
        #expect(suffix.lassos.paths.via[1] == 0)
        let blocked = try judge(.eventually)
        #expect(blocked.result.status == .satisfied)
        #expect(blocked.result.trace.path.isEmpty)
        let missing = try judge(.alwaysEventually, available: false)
        #expect(missing.result.status == .unavailable)
        #expect(missing.result.trace.path.isEmpty)
    }

    private struct Graph {
        let count: Int
        let rows: [[Int]]

        /// Bit `source * count + target` of `edges` is an edge.
        init(count: Int, edges: Int) {
            self.count = count
            rows = (0..<count).map { source in (0..<count).filter { edges >> (source * count + $0) & 1 == 1 } }
        }

        /// Action 1 on an edge to a later state, action 2 on an edge back or to itself.
        func checker(fairness: [(scope: Int, isStrong: Bool)]) -> TemporalGraphAdapter<Int, Int, Int> {
            let transitions = Dictionary(uniqueKeysWithValues: rows.enumerated().map { source, targets in
                (source, targets.map { GraphEdge(source: source, action: $0 > source ? 1 : 2, target: $0) })
            })
            return TemporalGraphAdapter(states: Set(0..<count), transitions: transitions, fairness: fairness,
                matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        }

        /// The fewest states on a path from one of `initial` to each state, through `allowed` only.
        func pathLengths(from initial: [Int], within allowed: Set<Int>) -> [Int: Int] {
            var lengths: [Int: Int] = [:]
            var frontier = initial.filter(allowed.contains)
            var length = 1
            while !frontier.isEmpty {
                var next: [Int] = []
                for state in frontier where lengths[state] == nil {
                    lengths[state] = length
                    next += rows[state].filter { allowed.contains($0) && lengths[$0] == nil }
                }
                frontier = next
                length += 1
            }
            return lengths
        }
    }

    private static let fairnessChoices: [[(scope: Int, isStrong: Bool)]] = [
        [], [(1, false)], [(1, true)], [(1, false), (2, true)], [(2, false)],
    ]

    /// Checks `<>goal`, `[]<>goal` and `<>[]goal` on one graph. Returns how many came back violated.
    private static func check(_ graph: Graph, goal: Int, initial: [Int], fairness: [(scope: Int, isStrong: Bool)]) throws
        -> Int {
        let checker = graph.checker(fairness: fairness)
        let all = Set(0..<graph.count)
        let negative = all.filter { goal >> $0 & 1 == 0 }
        let isGoal: @Sendable (Int, Int) throws -> Bool = { state, _ in goal >> state & 1 == 1 }
        // The states a counterexample's prefix may pass through, and the components its cycle may go around.
        let shapes: [(TemporalCondition<@Sendable (Int, Int) throws -> Bool>, prefix: Set<Int>, eligible: (Set<Int>) -> Bool)] = [
            (.eventually(isGoal), negative, { _ in true }),
            (.alwaysEventually(isGoal), all, { _ in true }),
            (.eventuallyAlways(isGoal), all, { !$0.isDisjoint(with: negative) }),
        ]
        var violated = 0
        for (property, prefixStates, eligible) in shapes {
            let analysis = try checker.analyze(property, initialStates: initial) { "\($0)" }
            let lengths = graph.pathLengths(from: initial, within: prefixStates)
            let shortest = analysis.fairComponents.filter(eligible).flatMap { $0 }.compactMap { lengths[$0] }.min()
            let label = "rows \(graph.rows) goal \(goal) initial \(initial) fairness \(fairness) \(property)"
            #expect(analysis.witness?.prefix.count == shortest, "\(label)")
            if analysis.witness?.prefix.count != shortest { throw CancellationError() }
            if analysis.witness != nil { violated += 1 }
        }
        return violated
    }

    @Test("The counterexample has the shortest possible prefix on every three-state graph",
          arguments: Array(stride(from: 0, to: 512, by: 32)))
    func everyThreeStateGraph(first: Int) throws {
        var violated = 0
        var questions = 0
        for edges in first..<(first + 32) {
            let graph = Graph(count: 3, edges: edges)
            for goal in 0..<8 {
                for initial in [[0], [0, 2]] {
                    for fairness in Self.fairnessChoices {
                        violated += try Self.check(graph, goal: goal, initial: initial, fairness: fairness)
                        questions += 1
                    }
                }
            }
        }
        #expect(questions == 2_560)
        // Each graph has a fair stuttering or cyclic witness for the empty goal,
        // even with just the unrestricted setting and one start.
        #expect(violated >= 32 * 3)
    }

    @Test("The counterexample has the shortest possible prefix on four-state graphs")
    func fourStateGraphs() throws {
        // A fixed sample of the 65,536 graphs on four states, which have more ties in prefix length.
        var seed: UInt64 = 0x5EED
        for _ in 0..<1_000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            for fairness in Self.fairnessChoices {
                _ = try Self.check(Graph(count: 4, edges: Int(seed >> 48)), goal: Int(seed >> 20) & 15, initial: [0],
                    fairness: fairness)
            }
        }
    }
}
