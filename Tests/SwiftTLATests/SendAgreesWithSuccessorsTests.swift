import SortAlgorithmsExampleModel
import SortedMergeExampleModel
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// What a call did: the snapshot it reached, or the error it threw.
private enum Outcome<Snapshot: Equatable>: Equatable {
    case reached(Snapshot)
    case missing, ambiguous
    case failed(NativeMachineEvaluationError)
    case other(String)

    init(_ body: () throws -> Snapshot) {
        do {
            self = .reached(try body())
        } catch GeneratedMachineError.noMatchingSuccessor {
            self = .missing
        } catch GeneratedMachineError.ambiguousAction {
            self = .ambiguous
        } catch let reason as NativeMachineEvaluationError {
            self = .failed(reason)
        } catch {
            self = .other(String(describing: error))
        }
    }
}

/// The operations of one generated machine that no protocol declares.
private struct Stepping<Machine: StateMachine> where Machine.Snapshot: Equatable {
    /// Every action the walk tries at a state, enabled or not.
    let actions: (Machine) throws -> [Machine.Action]
    let successors: (Machine, Machine.Action) throws -> [Machine]
    let send: (inout Machine, Machine.Action) throws -> Void

    /// What the successor list says `send` must do. The successor list is the step machine.
    private func required(_ machine: Machine, _ action: Machine.Action) -> Outcome<Machine.Snapshot> {
        Outcome {
            let next = try successors(machine, action)
            guard let first = next.first else { throw GeneratedMachineError.noMatchingSuccessor }
            guard next.count == 1 else { throw GeneratedMachineError.ambiguousAction }
            return first.snapshot
        }
    }

    /// Walks from each start. At every state, for every action, `send` must reach the one successor
    /// or throw what the successor list shows, and a throwing `send` must leave the state unchanged.
    /// Returns how often each outcome was seen.
    func walk(from starts: [Machine], steps: Int) throws -> (reached: Int, missing: Int, ambiguous: Int, failed: Int) {
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        var counts = (reached: 0, missing: 0, ambiguous: 0, failed: 0)
        for start in starts {
            var walker = start
            for _ in 0..<steps {
                var moves: [Machine] = []
                for action in try actions(walker) {
                    let prior = walker.snapshot
                    let expected = required(walker, action)
                    var sent = walker
                    let actual = Outcome { try send(&sent, action); return sent.snapshot }
                    #expect(actual == expected, "\(action) from \(prior)")
                    switch expected {
                    case .reached: counts.reached += 1
                    case .missing: counts.missing += 1
                    case .ambiguous: counts.ambiguous += 1
                    case .failed: counts.failed += 1
                    case .other(let description): Issue.record("unexpected error \(description)")
                    }
                    if case .reached = expected {} else { #expect(sent.snapshot == prior) }
                    // The copy that was sent must not have written through to the machine it was copied from.
                    #expect(walker.snapshot == prior)
                    moves += (try? successors(walker, action)) ?? []
                }
                guard !moves.isEmpty else { break }
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                walker = moves[Int((seed >> 33) % UInt64(moves.count))]
            }
        }
        return counts
    }
}

/// The operations of one sequential machine that no protocol declares.
private struct Running<Machine: StateMachine> where Machine.Snapshot: Equatable {
    let isTerminating: (Machine.Action) -> Bool
    let run: (inout Machine, Int) throws -> Int

    enum End: Equatable {
        case finished, deadlock, ambiguous
        case failed(NativeMachineEvaluationError)
        case other(String)
    }

    /// Steps `start` through `successors()`, the list a checking run reads, and requires
    /// `runToCompletion` to take the same steps, stop for the same reason and hold the same state.
    /// A run limited to fewer steps stops at its limit, holding the state after that many steps.
    @discardableResult
    func check(_ start: Machine) throws -> End? {
        var walker = start
        var steps = 0
        var end: End?
        var visited = [start.snapshot]
        while end == nil {
            do {
                let all = try walker.successors()
                let moves = all.filter { !isTerminating($0.action) }
                if moves.count == 1 {
                    walker = moves[0].machine
                    visited.append(walker.snapshot)
                    steps += 1
                } else if moves.isEmpty {
                    end = all.isEmpty ? .deadlock : .finished
                } else {
                    end = .ambiguous
                }
            } catch let failure as MachineActionEvaluationFailure<Machine.Action> {
                end = .failed(failure.reason)
            }
        }
        var machine = start
        let actual: End
        do {
            let taken = try run(&machine, 1_000)
            #expect(taken == steps)
            actual = .finished
        } catch RunToCompletionError.deadlock {
            actual = .deadlock
        } catch RunToCompletionError.ambiguousStep {
            actual = .ambiguous
        } catch let reason as NativeMachineEvaluationError {
            actual = .failed(reason)
        } catch {
            actual = .other(String(describing: error))
        }
        #expect(actual == end)
        #expect(machine.snapshot == walker.snapshot)
        for limit in 0..<steps {
            var limited = start
            #expect {
                _ = try run(&limited, limit)
            } throws: { error in
                guard case RunToCompletionError.stepLimitExceeded(let reported, _) = error else { return false }
                return reported == limit
            }
            #expect(limited.snapshot == visited[limit])
        }
        return end
    }
}

/// Plain Swift for `ConditionalScalarScan`: the fields, and the label the algorithm is at.
private struct PlainScan: Equatable {
    enum Label { case scan, settle, done }
    var cursor: Int
    var total: Int
    var bound: Int
    var parked: Int
    var label = Label.scan

    enum Step: Equatable {
        case next(PlainScan)
        case disabled
        case failure(NativeMachineEvaluationError)
    }

    private static func sum(_ left: Int, _ right: Int) throws -> Int {
        let result = left.addingReportingOverflow(right)
        if result.overflow { throw NativeMachineEvaluationError.integerOverflow(.addition, operands: [left, right]) }
        return result.partialValue
    }

    private static func element(_ input: [Int], at index: Int) throws -> Int {
        guard index >= 1, index <= input.count else {
            throw NativeMachineEvaluationError.indexOutOfBounds(index: index, count: input.count)
        }
        return input[index - 1]
    }

    /// Operands are evaluated in source order, so the first one that fails gives the error.
    func applying(_ action: ConditionalScalarScan.Action, input: [Int]) -> Step {
        var next = self
        do {
            switch (action, label) {
            case (.scan, .scan):
                guard cursor < bound else {
                    next.label = .settle
                    break
                }
                let value = try Self.element(input, at: cursor + 1)
                if value < 0 {
                    next.total = try Self.sum(total, total)
                } else if try Self.sum(total, value) > 5 {
                    next.total = 0
                } else {
                    next.total = total + value
                }
                next.cursor = cursor + 1
            case (.settle, .settle):
                guard total > 0 else { return .disabled }
                next.total = try Self.sum(total, total)
                next.parked = try Self.element(input, at: bound)
                next.label = .done
            default:
                return .disabled
            }
        } catch let reason as NativeMachineEvaluationError {
            return .failure(reason)
        } catch {
            return .disabled
        }
        return .next(next)
    }
}

private let sortInputs: [[Int]] = [[], [4], [2, 1], [3, 1, 2], [2, 2, 1, 3, 1], [5, 4, 3, 2, 1, 0]]

/// Every array over 0...2 with at most four elements.
private let smallArrays: [[Int]] = {
    var all: [[Int]] = [[]]
    var longest: [[Int]] = [[]]
    for _ in 0..<4 {
        longest = longest.flatMap { array in (0...2).map { array + [$0] } }
        all += longest
    }
    return all
}()

/// Graphs of one to six states from a fixed seed, with repeated edges and repeated initial states,
/// each searched for every reachable state and for one goal.
private func searchGraphs() -> [BreadthFirstTraceSearch.Configuration] {
    var seed: UInt64 = 0x5EED
    func next(_ bound: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 33) % UInt64(bound))
    }
    var graphs: [BreadthFirstTraceSearch.Configuration] = []
    for _ in 0..<120 {
        let states = 1 + next(6)
        var lists = [[Int]](repeating: [], count: states)
        for _ in 0..<next(12) { lists[next(states)].append(1 + next(states)) }
        let offsets = lists.indices.reduce(into: [0]) { offsets, state in offsets.append(offsets.last! + lists[state].count) }
        let initial = (0..<(1 + next(2))).map { _ in 1 + next(states) }
        for goal in [0, 1 + next(states)] {
            graphs.append(.init(stateCount: states, offsets: offsets, targets: lists.flatMap { $0 }, initial: initial, goal: goal))
        }
    }
    return graphs
}

private let mergeInputs: [(left: [Int], right: [Int])] = [
    ([], []), ([1], []), ([], [2, 2]), ([1, 3, 5], [2, 4, 6]), ([1, 1, 2, 7], [1, 2, 2, 9, 9]), ([-3, 0, 0], [-3, 8])
]

struct SendAgreesWithSuccessorsTests {
    @Test("a scalar step under conditions steps like plain Swift, with the same failing operand",
          arguments: [[Int](), [2], [-1, 3], [3, 3, -1], [1, -1, 2]])
    func conditionalScalarSteps(input: [Int]) throws {
        typealias Machine = ConditionalScalarScan.Machine
        var failures: [NativeMachineEvaluationError] = []
        var disabled = 0
        for start in try Machine.initialMachines(configuration: .init(input: input)) {
            var machine = start
            var plain = PlainScan(cursor: start.state.cursor, total: start.state.total, bound: start.state.bound,
                parked: start.state.parked)
            walk: while plain.label != .done {
                var moved = false
                for action in [Machine.Action.scan, .settle] {
                    let prior = machine.snapshot
                    var sent = machine
                    switch plain.applying(action, input: input) {
                    case .next(let after):
                        #expect(try machine.successors(for: action).count == 1)
                        try sent.send(action)
                        let state = sent.state
                        #expect(PlainScan(cursor: state.cursor, total: state.total, bound: state.bound,
                            parked: state.parked, label: after.label) == after)
                        #expect(try machine.successors(for: action).first?.snapshot == sent.snapshot)
                        (machine, plain, moved) = (sent, after, true)
                    case .disabled:
                        disabled += 1
                        #expect(try machine.successors(for: action).isEmpty)
                        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try sent.send(action) }
                        #expect(sent.snapshot == prior)
                    case .failure(let reason):
                        failures.append(reason)
                        #expect(throws: reason) { _ = try machine.successors(for: action) }
                        #expect(throws: reason) { try sent.send(action) }
                        #expect(sent.snapshot == prior)
                        var run = machine
                        #expect(throws: reason) { _ = try run.runToCompletion(maximumSteps: 100) }
                        #expect(run.snapshot == prior)
                    }
                    if moved { continue walk }
                }
                break
            }
        }
        #expect(disabled > 0)
        if input == [-1, 3] {
            let big = Int.max
            #expect(failures.contains(.integerOverflow(.addition, operands: [big, big])))
            #expect(failures.contains(.integerOverflow(.addition, operands: [big, 3])))
            #expect(failures.contains(.indexOutOfBounds(index: 3, count: 2)))
            #expect(failures.contains(.indexOutOfBounds(index: 0, count: 2)))
        }
    }

    @Test("send reaches the one successor, or throws what the successor list shows, at every state of a walk")
    func sendAgreesWithSuccessors() throws {
        func stepping<Machine: StateMachine>(
            _ actions: [Machine.Action], successors: @escaping (Machine, Machine.Action) throws -> [Machine],
            send: @escaping (inout Machine, Machine.Action) throws -> Void
        ) -> Stepping<Machine> {
            Stepping(actions: { _ in actions }, successors: successors, send: send)
        }
        var totals = (reached: 0, missing: 0, ambiguous: 0, failed: 0)
        func add(_ counts: (reached: Int, missing: Int, ambiguous: Int, failed: Int)) {
            #expect(counts.reached > 0)
            totals = (totals.reached + counts.reached, totals.missing + counts.missing,
                totals.ambiguous + counts.ambiguous, totals.failed + counts.failed)
        }

        for input in [[Int](), [2], [-1, 3], [3, 3, -1], [1, -1, 2]] {
            add(try stepping(ConditionalScalarScan.Action.allCases, successors: { try $0.successors(for: $1) },
                send: { try $0.send($1) })
                .walk(from: ConditionalScalarScan.Machine.initialMachines(configuration: .init(input: input)), steps: 12))
            add(try stepping(SequentialInputSum.Action.allCases, successors: { try $0.successors(for: $1) },
                send: { try $0.send($1) })
                .walk(from: SequentialInputSum.Machine.initialMachines(configuration: .init(input: input)), steps: 12))
        }
        for (left, right) in mergeInputs {
            add(try stepping(SortedMerge.Action.allCases, successors: { try $0.successors(for: $1) },
                send: { try $0.send($1) })
                .walk(from: SortedMerge.Machine.initialMachines(configuration: .init(left: left, right: right)), steps: 40))
        }
        add(try stepping(SequentialDoubling.Action.allCases, successors: { try $0.successors(for: $1) },
            send: { try $0.send($1) }).walk(from: SequentialDoubling.Machine.initialMachines(), steps: 8))
        add(try stepping(SequentialTwoArmStep.Action.allCases, successors: { try $0.successors(for: $1) },
            send: { try $0.send($1) }).walk(from: SequentialTwoArmStep.Machine.initialMachines(), steps: 8))
        add(try stepping(SequentialTwoMemberChoice.Action.allCases, successors: { try $0.successors(for: $1) },
            send: { try $0.send($1) }).walk(from: SequentialTwoMemberChoice.Machine.initialMachines(), steps: 8))
        add(try stepping(SequentialBlockedStep.Action.allCases, successors: { try $0.successors(for: $1) },
            send: { try $0.send($1) }).walk(from: SequentialBlockedStep.Machine.initialMachines(), steps: 8))
        add(try stepping(InPlaceSetSteps.Action.allCases, successors: { try $0.successors(for: $1) },
            send: { try $0.send($1) }).walk(from: InPlaceSetSteps.Machine.initialMachines(), steps: 200))
        add(try stepping(InPlaceDictionarySteps.Action.allCases, successors: { try $0.successors(for: $1) },
            send: { try $0.send($1) }).walk(from: InPlaceDictionarySteps.Machine.initialMachines(), steps: 200))
        add(try stepping(InPlacePairedSteps.Action.allCases, successors: { try $0.successors(for: $1) },
            send: { try $0.send($1) }).walk(from: InPlacePairedSteps.Machine.initialMachines(), steps: 200))
        // Element writes whose index leaves the array on both sides.
        add(try stepping(InPlaceArraySteps.Action.allCases, successors: { try $0.successors(for: $1) },
            send: { try $0.send($1) }).walk(from: InPlaceArraySteps.Machine.initialMachines(), steps: 200))
        for input in sortInputs {
            add(try stepping(BubbleSort.Action.allCases, successors: { try $0.successors(for: $1) },
                send: { try $0.send($1) })
                .walk(from: BubbleSort.Machine.initialMachines(configuration: .init(input: input)), steps: 80))
            add(try stepping(InsertionSort.Action.allCases, successors: { try $0.successors(for: $1) },
                send: { try $0.send($1) })
                .walk(from: InsertionSort.Machine.initialMachines(configuration: .init(input: input)), steps: 80))
            add(try stepping(SelectionSort.Action.allCases, successors: { try $0.successors(for: $1) },
                send: { try $0.send($1) })
                .walk(from: SelectionSort.Machine.initialMachines(configuration: .init(input: input)), steps: 80))
            add(try stepping(MergeSort.Action.allCases, successors: { try $0.successors(for: $1) },
                send: { try $0.send($1) })
                .walk(from: MergeSort.Machine.initialMachines(configuration: .init(input: input)), steps: 120))
        }
        // Payloads inside and outside each action's domain.
        var payloads: [InPlacePayloadSteps.Action] = []
        for value in -1...4 { payloads += [.put(value: value), .take(value: value), .putSum(value: value)] }
        for key in -1...3 { payloads += (0...3).map { .tally(key: key, amount: $0) } }
        add(try stepping(payloads, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
            .walk(from: InPlacePayloadSteps.Machine.initialMachines(), steps: 100))

        // The walks met every kind of outcome.
        #expect(totals.missing > 0 && totals.ambiguous > 0 && totals.failed > 0)
    }

    @Test("a run to completion takes the steps the successor list gives and stops where it stops")
    func runAgreesWithSuccessors() throws {
        for input in [[Int](), [2], [-1, 3], [3, 3, -1], [1, -1, 2]] {
            let scan = Running<ConditionalScalarScan.Machine>(isTerminating: { $0 == .Terminating },
                run: { try $0.runToCompletion(maximumSteps: $1) })
            for start in try ConditionalScalarScan.Machine.initialMachines(configuration: .init(input: input)) {
                try scan.check(start)
            }
            let sum = Running<SequentialInputSum.Machine>(isTerminating: { $0 == .Terminating },
                run: { try $0.runToCompletion(maximumSteps: $1) })
            for start in try SequentialInputSum.Machine.initialMachines(configuration: .init(input: input)) {
                try sum.check(start)
            }
        }
        let merge = Running<SortedMerge.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        let sorted = smallArrays.filter { $0 == $0.sorted() && $0.count <= 3 }
        for (left, right) in mergeInputs + sorted.flatMap({ left in sorted.map { (left, $0) } }) {
            for start in try SortedMerge.Machine.initialMachines(configuration: .init(left: left, right: right)) {
                try merge.check(start)
            }
        }
        let search = Running<BreadthFirstTraceSearch.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        var traces = 0
        for configuration in searchGraphs() {
            for start in try BreadthFirstTraceSearch.Machine.initialMachines(configuration: configuration) {
                #expect(try search.check(start) == .finished)
                var machine = start
                try machine.runToCompletion(maximumSteps: configuration.stepBound)
                if !machine.state.trace.isEmpty { traces += 1 }
            }
        }
        // Some searches find their goal and walk back a trace.
        #expect(traces > 0)
        // Writes in one arm of a condition, some of which fail, and an overflow after the arms.
        let writes = Running<ConditionalCollectionWrites.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        let entries = [Int.min, 0, 2, 6, 7, 8, 11, 13, 14]
        var scripts: [[Int]] = [[]]
        var longest: [[Int]] = [[]]
        for _ in 0..<3 {
            longest = longest.flatMap { script in entries.map { script + [$0] } }
            scripts += longest
        }
        var ends: [String: Int] = [:]
        for script in scripts {
            for start in try ConditionalCollectionWrites.Machine.initialMachines(configuration: .init(script: script)) {
                switch try writes.check(start) {
                case .finished: ends["finished", default: 0] += 1
                case .failed(.indexOutOfBounds): ends["index", default: 0] += 1
                case .failed(.integerOverflow): ends["overflow", default: 0] += 1
                default: ends["other", default: 0] += 1
                }
            }
        }
        // The scripts reach every kind of end: the last step, an index past the end in an arm, an overflow.
        #expect(ends["finished", default: 0] > 0 && ends["index", default: 0] > 0 && ends["overflow", default: 0] > 0)
        #expect(ends["other"] == nil)
        let bubble = Running<BubbleSort.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        let insertion = Running<InsertionSort.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        let selection = Running<SelectionSort.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        let mergeSort = Running<MergeSort.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        for input in sortInputs + smallArrays {
            for start in try BubbleSort.Machine.initialMachines(configuration: .init(input: input)) { try bubble.check(start) }
            for start in try InsertionSort.Machine.initialMachines(configuration: .init(input: input)) { try insertion.check(start) }
            for start in try SelectionSort.Machine.initialMachines(configuration: .init(input: input)) { try selection.check(start) }
            for start in try MergeSort.Machine.initialMachines(configuration: .init(input: input)) { try mergeSort.check(start) }
        }
        let doubling = Running<SequentialDoubling.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        for start in try SequentialDoubling.Machine.initialMachines() { try doubling.check(start) }
        let arms = Running<SequentialTwoArmStep.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        for start in try SequentialTwoArmStep.Machine.initialMachines() { try arms.check(start) }
        let members = Running<SequentialTwoMemberChoice.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        for start in try SequentialTwoMemberChoice.Machine.initialMachines() { try members.check(start) }
        // A step sent between inline steps, which then write the buffers the machine held during the send.
        let between = Running<SequentialSendBetweenInlineSteps.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        for start in try SequentialSendBetweenInlineSteps.Machine.initialMachines() {
            #expect(try between.check(start) == .finished)
            #expect(start.state.items.isEmpty)
        }
        let blocked = Running<SequentialBlockedStep.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        for start in try SequentialBlockedStep.Machine.initialMachines() { try blocked.check(start) }
    }

    /// The engine's machines the product runs, on every graph their model tests enumerate: each graph of up
    /// to three states with every set of initial states and every goal, and every graph of up to three
    /// nodes with every set of seeds (closure) or with its dependencies (order).
    @Test("the engine's run to completion takes the steps the successor list gives, on every small graph",
          arguments: 0...3)
    func engineRunsAgreeWithSuccessors(count: Int) throws {
        let search = Running<ShortestTraceSearch.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        let closure = Running<ReachableClosure.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        let order = Running<DependencyOrder.Machine>(isTerminating: { $0 == .Terminating },
            run: { try $0.runToCompletion(maximumSteps: $1) })
        var runs = 0
        for graph in NumberedDependencies.all(count: count) {
            let offsets = graph.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) }
            let targets = Array(graph.joined())
            for chosen in 0..<(1 << count) {
                let subset = (0..<count).filter { chosen & (1 << $0) != 0 }.map { $0 + 1 }
                for goal in 0...count {
                    let configuration = ShortestTraceSearch.Configuration(stateCount: count, offsets: offsets,
                        targets: targets, initial: subset, goal: goal)
                    for start in try ShortestTraceSearch.Machine.initialMachines(configuration: configuration) {
                        #expect(try search.check(start) == .finished, "\(graph), initial \(subset), goal \(goal)")
                        runs += 1
                    }
                }
                for start in try ReachableClosure.Machine.initialMachines(
                    configuration: .init(successors: graph, seeds: subset)) {
                    #expect(try closure.check(start) == .finished, "\(graph), seeds \(subset)")
                    runs += 1
                }
            }
            for start in try DependencyOrder.Machine.initialMachines(configuration: .init(dependencies: graph)) {
                #expect(try order.check(start) == .finished, "\(graph)")
                runs += 1
            }
        }
        let graphs = 1 << (count * count)
        #expect(runs == graphs * (1 << count) * (count + 2) + graphs)
    }
}
