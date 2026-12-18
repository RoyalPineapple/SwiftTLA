import SortedMergeExampleModel
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// How a plain Swift transcription of an algorithm runs: the state after each step, the initial state first,
/// and the evaluation error of the step that fails, if one fails.
private struct PlainRun<State: Equatable> {
    var states: [State]
    var failure: NativeMachineEvaluationError?

    /// Steps `start` with `step` until it gives nil (the algorithm has ended) or fails.
    init(_ start: State, step: (State) -> Result<State, NativeMachineEvaluationError>?) {
        states = [start]
        failure = nil
        while let next = step(states[states.count - 1]) {
            switch next {
            case .success(let state): states.append(state)
            case .failure(let reason):
                failure = reason
                return
            }
        }
    }

    /// Requires `run` to take the plain steps: the whole run ends as the plain run ends, holding its last state,
    /// and a run limited to fewer steps stops at its limit holding the state after that many steps.
    func check<Machine>(_ start: Machine, view: (Machine) -> State, run: (inout Machine, Int) throws -> Int,
                        sourceLocation: SourceLocation = #_sourceLocation) {
        let steps = states.count - 1
        var whole = start
        do {
            let taken = try run(&whole, 10_000)
            #expect(failure == nil && taken == steps, "took \(taken) of \(steps) steps", sourceLocation: sourceLocation)
        } catch let reason as NativeMachineEvaluationError {
            #expect(reason == failure, sourceLocation: sourceLocation)
        } catch {
            Issue.record("unexpected error \(error)", sourceLocation: sourceLocation)
        }
        #expect(view(whole) == states[steps], sourceLocation: sourceLocation)
        for limit in 0..<steps {
            var limited = start
            #expect(sourceLocation: sourceLocation) {
                _ = try run(&limited, limit)
            } throws: { error in
                guard case RunToCompletionError.stepLimitExceeded(let reported, _) = error else { return false }
                return reported == limit
            }
            #expect(view(limited) == states[limit], sourceLocation: sourceLocation)
        }
    }
}

private func checkedSum(_ left: Int, _ right: Int) throws -> Int {
    let result = left.addingReportingOverflow(right)
    if result.overflow { throw NativeMachineEvaluationError.integerOverflow(.addition, operands: [left, right]) }
    return result.partialValue
}

private func checkIndex(_ index: Int, count: Int) throws {
    guard index >= 1, index <= count else { throw NativeMachineEvaluationError.indexOutOfBounds(index: index, count: count) }
}

/// Plain Swift for `ConditionalCollectionWrites`. The statements of a step run in order, each reading what the
/// ones before it wrote; a step that fails writes nothing.
private struct PlainCollectionWrites: Equatable {
    var items = [5, 6, 7]
    var seen = Set<Int>()
    var counts: [Int: Int] = [:]
    var cursor = 0
    var total = 0
    var done = false

    init() {}

    init(_ state: ConditionalCollectionWrites.State, done: Bool) {
        (items, seen, counts, cursor, total, self.done) = (state.items, state.seen, state.counts, state.cursor, state.total, done)
    }

    func applying(_ script: [Int]) -> Result<Self, NativeMachineEvaluationError>? {
        guard !done else { return nil }
        var next = self
        guard cursor < script.count else {
            next.done = true
            return .success(next)
        }
        do {
            next.cursor += 1
            let entry = script[next.cursor - 1]
            if entry > 10 {
                try checkIndex(entry - 10, count: next.items.count)
                next.items[entry - 11] = next.total
                next.seen.insert(entry)
            } else if entry > 5 {
                try checkIndex(entry - 5, count: next.items.count)
                try checkIndex(next.items.count, count: next.items.count)
                next.items.swapAt(entry - 6, next.items.count - 1)
                next.counts[entry] = next.items[0]
            } else if entry > 0 {
                next.items.append(next.total)
                next.seen.remove(entry + 10)
            } else {
                next.items += [next.total, next.cursor]
            }
            next.total = try checkedSum(next.total, entry)
        } catch let reason as NativeMachineEvaluationError {
            return .failure(reason)
        } catch {
            preconditionFailure("\(error)")
        }
        return .success(next)
    }
}

/// Plain Swift for `SequentialSendBetweenInlineSteps`, with the label the algorithm is at.
private struct PlainSendBetween: Equatable {
    enum Label { case grow, pick, mark, finish, done }
    var items: [Int] = []
    var rounds = 0
    var label = Label.grow

    func step() -> Result<Self, NativeMachineEvaluationError>? {
        var next = self
        switch label {
        case .grow:
            if rounds < 4 {
                next.items.append(rounds)
                next.label = .pick
            } else {
                next.label = .finish
            }
        case .pick:
            next.items.append(rounds % 2 == 0 ? 10 : 20)
            next.label = .mark
        case .mark:
            next.items[0] = rounds
            next.rounds += 1
            next.label = .grow
        case .finish: next.label = .done
        case .done: return nil
        }
        return .success(next)
    }
}

/// Plain Swift for `SortedMerge`, with the label the algorithm is at.
private struct PlainMerge: Equatable {
    enum Label { case pick, append, finish, done }
    var leftTaken = 0
    var rightTaken = 0
    var candidate = 0
    var merged: [Int] = []
    var label = Label.pick

    func step(left: [Int], right: [Int]) -> Result<Self, NativeMachineEvaluationError>? {
        var next = self
        switch label {
        case .pick:
            guard leftTaken < left.count || rightTaken < right.count else {
                next.label = .finish
                break
            }
            if rightTaken == right.count || (leftTaken < left.count && left[leftTaken] <= right[rightTaken]) {
                next.candidate = left[leftTaken]
                next.leftTaken += 1
            } else {
                next.candidate = right[rightTaken]
                next.rightTaken += 1
            }
            next.label = merged.last == next.candidate ? .pick : .append
        case .append:
            next.merged.append(candidate)
            next.label = .pick
        case .finish: next.label = .done
        case .done: return nil
        }
        return .success(next)
    }
}

/// Runs to completion take the steps of a plain Swift transcription of their algorithm, end the way it ends,
/// and stop at a step limit with the state after that many steps.
struct RunMatchesPlainSwiftTests {
    @Test("writes in one arm of a condition and a sum after the arms run like plain Swift")
    func conditionalCollectionWrites() throws {
        let entries = [Int.min, 0, 2, 6, 7, 8, 11, 13, 14]
        var scripts: [[Int]] = [[]]
        var longest: [[Int]] = [[]]
        for _ in 0..<3 {
            longest = longest.flatMap { script in entries.map { script + [$0] } }
            scripts += longest
        }
        var ends: [String: Int] = [:]
        for script in scripts {
            let plain = PlainRun(PlainCollectionWrites()) { $0.applying(script) }
            switch plain.failure {
            case nil: ends["finished", default: 0] += 1
            case .indexOutOfBounds: ends["index", default: 0] += 1
            case .integerOverflow: ends["overflow", default: 0] += 1
            default: ends["other", default: 0] += 1
            }
            // A script whose plain run fails traps in the author's method, which stops the process: it is not run here.
            guard plain.failure == nil else { continue }
            let start = try ConditionalCollectionWrites.Machine.makeMachine(configuration: .init(script: script))
            // The algorithm has ended when only the terminating action is enabled.
            plain.check(start, view: { machine in
                PlainCollectionWrites(machine.state, done: (try? machine.enabledActions()) == [.Terminating])
            }, run: { try $0.runToCompletion(maximumSteps: $1) })
        }
        // The scripts reach every kind of end: the last step, an index past the end in an arm, an overflow.
        #expect(ends["finished", default: 0] > 0 && ends["index", default: 0] > 0 && ends["overflow", default: 0] > 0)
        #expect(ends["other"] == nil)
    }

    @Test("a step sent between steps that write in place runs like plain Swift")
    func sendBetweenStepsInPlace() throws {
        typealias Machine = SequentialSendBetweenInlineSteps.Machine
        let plain = PlainRun(PlainSendBetween()) { $0.step() }
        // Each round appends its number and 10 or 20, then writes its number over the first item.
        #expect(plain.states.last?.items == [3, 10, 1, 20, 2, 10, 3, 20])
        // The label is the one action enabled there.
        func label(of machine: Machine) -> PlainSendBetween.Label? {
            switch try? machine.enabledActions() {
            case [.grow]: .grow
            case [.pick]: .pick
            case [.mark]: .mark
            case [.finish]: .finish
            case [.Terminating]: .done
            default: nil
            }
        }
        for start in try Machine.initialMachines() {
            plain.check(start, view: { machine in
                PlainSendBetween(items: machine.state.items, rounds: machine.state.rounds, label: label(of: machine) ?? .done)
            }, run: { try $0.runToCompletion(maximumSteps: $1) })
            #expect(start.state.items.isEmpty)
        }
    }

    @Test("a sorted merge runs like plain Swift on every pair of short sorted inputs")
    func sortedMerge() throws {
        typealias Machine = SortedMerge.Machine
        func label(of machine: Machine) -> PlainMerge.Label? {
            switch try? machine.enabledActions() {
            case [.pick]: .pick
            case [.append]: .append
            case [.finish]: .finish
            case [.Terminating]: .done
            default: nil
            }
        }
        let values = [[Int](), [1], [2], [1, 1], [1, 2], [2, 2], [0, 1, 2], [1, 1, 2], [-3, 0, 0], [-3, 8]]
        for left in values {
            for right in values {
                let plain = PlainRun(PlainMerge()) { $0.step(left: left, right: right) }
                #expect(plain.failure == nil)
                #expect(plain.states.last?.merged == Array(Set(left + right)).sorted())
                let start = try Machine.makeMachine(configuration: .init(left: left, right: right))
                plain.check(start, view: { machine in
                    PlainMerge(leftTaken: machine.state.leftTaken, rightTaken: machine.state.rightTaken,
                        candidate: machine.state.candidate, merged: machine.state.merged, label: label(of: machine) ?? .done)
                }, run: { try $0.runToCompletion(maximumSteps: $1) })
            }
        }
    }
}
