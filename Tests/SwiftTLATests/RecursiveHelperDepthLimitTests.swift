import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A recursive helper runs under the evaluation depth limit that every formal call shares. A recursion that does not
/// end stops with `recursionDepthExceeded`, whether the machine keeps a pending return for each call or runs a tail
/// call as a loop, and the step commits nothing. Neither form grows the Swift stack with the recursion.
@Suite("Recursive helpers stop at the evaluation depth limit and keep the stack flat")
struct RecursiveHelperDepthLimitTests {
    static let limit = _NativeMachineOperations.maximumRecursiveDepth

    /// Fails if the machine recursed on the Swift stack instead (the test process dies of a stack overflow), or if a
    /// loop stopped counting toward the limit (the step never returns).
    @Test("a recursion that does not end stops at the depth limit and commits nothing",
          arguments: [RunawayRecursiveHelper.Action.climb, .spin])
    func runawayRecursionStopsAtTheLimit(action: RunawayRecursiveHelper.Action) throws {
        var machine = try RunawayRecursiveHelper.Machine.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.recursionDepthExceeded(Self.limit)) {
            try machine.send(action)
        }
        #expect(machine.state == before)
    }

    /// The limit is an execution limit, not a model failure: the checker stops with it and reports no evaluation
    /// failure of the model.
    @Test("the checker stops at the depth limit of a runaway recursion",
          arguments: [RunawayRecursiveHelper.Action.climb, .spin])
    func checkerStopsAtTheLimit(action: RunawayRecursiveHelper.Action) throws {
        let machine = try RunawayRecursiveHelper.Machine.makeMachine()
        var modelFailures = 0
        #expect(throws: NativeMachineEvaluationError.recursionDepthExceeded(Self.limit)) {
            try MachineValidator.run(initialMachines: [machine], maximumStates: 10,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { event in
                if case .evaluationFailure = event { modelFailures += 1 }
            }
        }
        #expect(modelFailures == 0)
    }

    /// A Darwin secondary thread has a 512 KB stack. 4,000 Swift frames of a generated step do not fit in it; the
    /// tail call runs as a loop and the other call keeps its pending returns on the heap.
    @Test("deep recursions complete on a thread with a 512 KB stack, and a deeper one stops at the limit")
    func deepRecursionFitsASecondaryThreadStack() async throws {
        let outcome = try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result { () throws -> (counted: Int, measured: Int, beyond: (any Error)?) in
                    var machine = try DeepRecursiveHelper.Machine.makeMachine()
                    try machine.send(.countWithinTheLimit)
                    let counted = machine.state.result
                    var measuring = try DeepRecursiveHelper.Machine.makeMachine()
                    try measuring.send(.measureWithinTheLimit)
                    var beyond: (any Error)?
                    do { try machine.send(.countBeyondTheLimit) } catch { beyond = error }
                    return (counted, measuring.state.result, beyond)
                })
            }
            thread.stackSize = 512 * 1024
            thread.start()
        }
        #expect(outcome.counted == 4_000)
        #expect(outcome.measured == 4_000)
        #expect(outcome.beyond as? NativeMachineEvaluationError == .recursionDepthExceeded(Self.limit))
    }
}
