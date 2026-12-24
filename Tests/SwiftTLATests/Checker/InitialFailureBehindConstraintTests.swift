import SwiftTLA
import SwiftTLAMacros
import Testing

/// Two initial states: `pick == 0` evaluates and the constraint leaves it out; `pick == 1` overflows.
@TLAModel
struct InitialFailureBehindConstraint {
    private static let maximum = 9_223_372_036_854_775_807

    private(set) var pick: Int
    private(set) var total: Int

    init() {
        pick = #anyOf(0...1)
        total = pick + Self.maximum
    }

    @Action mutating func reset() throws {
        try #when(pick == 1)
        pick = 0
    }

    @Constraint var leavesOutTheGoodStart: Bool { pick == 1 }
}

struct InitialFailureBehindConstraintTests {
    @Test("a failure in one initial state is the result when the constraint admits no other",
          arguments: [false, true])
    func reportsTheInitialFailure(stopOnViolation: Bool) throws {
        let request = CheckRequest<InitialFailureBehindConstraint.Machine>("initial", checking: [])
        let result = try request.runValidation(maximumStates: 4, checking: request.checking,
            stopOnViolation: stopOnViolation, stopOnReachability: false) { _ in }
        #expect(result.states == 0)
        #expect(result.completion == .evaluationFailure(.integerOverflow(.addition, operands: [1, Int.max])))
    }
}
