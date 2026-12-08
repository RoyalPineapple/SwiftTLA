import SwiftTLA
import Testing
import UpstreamPorts

struct BoundedBTreeCorpusReadFailureTests {
    @Test("GetValue reports the first argument failure and preserves the whole snapshot")
    func firstArgumentFailure() throws {
        let config = try BoundedBTree.Machine.Configuration(maxKey: 1, maxNode: 1, capacity: 1, values: [.x])
        let initial = try BoundedBTree.Machine.makeMachine(configuration: config).state
        let failures: [(BoundedBTree.Argument, NativeMachineEvaluationError)] = [
            (.second(.absent), .noMatchingCase),
            (.first([]), .indexOutOfBounds(index: 1, count: 0)),
            (.first([.second(.x)]), .noMatchingCase),
        ]
        for (arguments, failure) in failures {
            let state = BoundedBTree.Machine.State(isLeaf: initial.isLeaf, keysOf: initial.keysOf,
                childOf: initial.childOf, lastOf: initial.lastOf, valOf: initial.valOf,
                root: initial.root, focus: initial.focus, toSplit: initial.toSplit,
                op: initial.op, args: arguments, ret: initial.ret, state: .get)
            var machine = BoundedBTree.Machine._machineForRefinement(state, configuration: config)
            let before = machine.snapshot
            #expect(throws: failure) { try machine.send(.read) }
            #expect(machine.snapshot == before)
        }
    }
}
