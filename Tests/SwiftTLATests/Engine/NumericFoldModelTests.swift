@testable import SwiftTLA
import Testing

struct NumericFoldModelTests {
    @Test("the exact mathematical sum agrees with cancellation within a small integer range")
    func checksCancellation() throws {
        let values = [[0], [-4, -4, 4], [4, 4, -4], [-4, -4, 1], [4, 4, -1], [], [-2, 1, 1]]
        for operands in values {
            let scenario = CheckRequest<NumericFold.Machine>("sum", configuration: .init(
                operands: operands, minimum: -5, maximum: 5),
                checking: Set(NumericFold.Machine.Property.allCases), deadlock: nil)
            let graph = try scenario.explore(maximumStates: 100)
            #expect(graph.safetyViolations.isEmpty)
            let done = graph.transitions.filter { $0.value.contains { $0.action == .Terminating } }.map(\.key.state)
            let expected = operands.reduce(0, +)
            #expect(done.count == 1)
            #expect(done.first?.overflow == !(-5...5).contains(expected))
            if (-5...5).contains(expected) { #expect(done.first?.total == expected) }
        }
    }

    @Test("full-width sum claims detect exact success, genuine overflow and lost operands")
    func checksExactClaims() throws {
        let operands: [[Int]] = [[Int.max, 1, -1], [Int.min, -1, 1], [Int.max, Int.max, Int.min],
            [Int.min, Int.max, 1], [Int.max, 1], [Int.min, Int.min, Int.max]]
        let expected: [Int?] = [Int.max, Int.min, Int.max - 1, 0, nil, nil]
        for (values, result) in zip(operands, expected) {
            let configuration = NumericFold.Configuration(operands: values, minimum: Int.min, maximum: Int.max)
            let scenario = CheckRequest<NumericFold.Machine>("full-width sum", configuration: configuration,
                checking: Set(NumericFold.Machine.Property.allCases), deadlock: nil)
            let graph = try scenario.explore(maximumStates: 100)
            #expect(graph.safetyViolations.isEmpty)
            let end = try #require(graph.transitions.first { $0.value.contains { $0.action == .Terminating } }?.key)
            let finished = end.state
            #expect(finished.overflow == (result == nil))
            if let result { #expect(finished.total == result) }
            var wrong = finished
            wrong.overflow.toggle()
            let corrupted = try NumericFold.Machine._machineForRefinement(
                wrong, carrying: end._swiftTLACarried, configuration: configuration)
            #expect(try corrupted.violatedInvariants(checking: [.resultMatchesMathematicalSum], atLevel: 1) == [.resultMatchesMathematicalSum])
        }
        let configuration = NumericFold.Configuration(operands: [Int.max, Int.min, 5], minimum: Int.min, maximum: Int.max)
        let start = try NumericFold.Machine.makeMachine(configuration: configuration)
        var state = start.state
        state.negative.removeAll()
        let lost = try NumericFold.Machine._machineForRefinement(
            state, carrying: start.snapshot._swiftTLACarried, configuration: configuration)
        #expect(try lost.violatedInvariants(checking: [.cancellationConservesExactSum], atLevel: 1) == [.cancellationConservesExactSum])
    }

    @Test("opposite-sign cancellation prevents false overflow at either Swift integer bound")
    func checksFullIntegerRange() throws {
        #expect(try _NativeMachineOperations.sum([Int.max, 1, -1]) == Int.max)
        #expect(try _NativeMachineOperations.sum([Int.min, -1, 1]) == Int.min)
        #expect(try _NativeMachineOperations.sum([Int.max, Int.max, Int.min]) == Int.max - 1)
        #expect(try _NativeMachineOperations.sum([Int.min, Int.max, 1]) == 0)
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.summation, operands: [1, Int.max])) {
            try _NativeMachineOperations.sum([Int.max, 1])
        }
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.summation, operands: [Int.min, Int.min, Int.max])) {
            try _NativeMachineOperations.sum([Int.min, Int.min, Int.max])
        }
    }
}
