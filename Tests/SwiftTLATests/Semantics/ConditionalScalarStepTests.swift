import ModelRunSupport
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

/// A step that writes scalars under conditions steps like plain Swift through `successors` and `send`.
/// A step that plain Swift finds failing is not sent: it traps in the author's method.
struct ConditionalScalarStepTests {
    @Test("a scalar step under conditions steps like plain Swift",
          arguments: [[Int](), [2], [-1, 3], [3, 3, -1], [1, -1, 2]])
    func conditionalScalarSteps(input: [Int]) throws {
        typealias Machine = ConditionalScalarScan.Machine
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
                        try sent.step(action)
                        let state = sent.state
                        #expect(PlainScan(cursor: state.cursor, total: state.total, bound: state.bound,
                            parked: state.parked, label: after.label) == after)
                        #expect(try machine.successors(for: action).first?.snapshot == sent.snapshot)
                        (machine, plain, moved) = (sent, after, true)
                    case .disabled:
                        disabled += 1
                        #expect(try machine.successors(for: action).isEmpty)
                        #expect { try sent.step(action) } throws: { isRefusal($0) }
                        #expect(sent.snapshot == prior)
                    case .failure:
                        break
                    }
                    if moved { continue walk }
                }
                break
            }
        }
        #expect(disabled > 0)
    }
}

// The steps plain Swift finds failing trap in the author's method, which stops the program, as it does in the app.
#if os(macOS) || os(Linux)
extension ConditionalScalarStepTests {
    @Test("a scan whose condition overflows stops the process")
    func overflowingConditionStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ConditionalScalarScan.Machine.makeMachine(
                .init(cursor: 0, total: Int.max, bound: 1, parked: 0), configuration: .init(input: [2]))
            guard machine.state.total == .max, machine.state.cursor == 0 else { return }
            try atTrap { try machine.step(.scan) }
        })
    }

    @Test("a scan that reads past the end of the input stops the process")
    func readPastInputStops() async {
        expectTrap(.index, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ConditionalScalarScan.Machine.makeMachine(
                .init(cursor: 0, total: 0, bound: 1, parked: 0), configuration: .init(input: []))
            guard machine.state.cursor < machine.state.bound else { return }
            try atTrap { try machine.step(.scan) }
        })
    }
}
#endif
