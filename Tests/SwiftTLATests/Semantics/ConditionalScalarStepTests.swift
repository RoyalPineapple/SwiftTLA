import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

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

/// A step that writes scalars under conditions steps like plain Swift through `successors`, `send` and a run,
/// and fails in the same operand.
struct ConditionalScalarStepTests {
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
}
