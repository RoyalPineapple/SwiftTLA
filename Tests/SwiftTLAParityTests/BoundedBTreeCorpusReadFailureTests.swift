import SwiftTLA
import Testing
import UpstreamPorts

/// GetValue reads its key from the request in `args`. The request type holds `nil`, `<<k>>` or `<<k, v>>`, so an empty
/// argument list or a first argument that is not a key cannot be built. `GetReq` is the only step that enters
/// `get_value`, and it always stores a key; a state that reaches GetValue with no request is never reached.
struct BoundedBTreeCorpusReadFailureTests {
    @Test("GetValue answers a key request from the tree")
    func keyRequest() throws {
        let machine = try read(.key(1))
        #expect(machine.state.ret == .atom(.missing))
        #expect(machine.state.state == .ready)
    }

    @Test("GetValue with no request leaves the reply unset and returns to ready")
    func absentArguments() throws {
        let machine = try read(.noArguments)
        #expect(machine.state.ret == .atom(.absent))
        #expect(machine.state.state == .ready)
    }

    /// Sends GetValue from the initial state with `arguments` as the request.
    private func read(_ arguments: BoundedBTree.Argument) throws -> BoundedBTree.Machine {
        let config = BoundedBTree.Machine.Configuration(maxKey: 1, maxNode: 1, capacity: 1, values: [.x])
        let initial = try BoundedBTree.Machine.makeMachine(configuration: config).state
        let state = BoundedBTree.Machine.State(isLeaf: initial.isLeaf, keysOf: initial.keysOf,
            childOf: initial.childOf, lastOf: initial.lastOf, valOf: initial.valOf,
            root: initial.root, focus: initial.focus, toSplit: initial.toSplit,
            op: initial.op, args: arguments, ret: initial.ret, state: .get)
        var machine = BoundedBTree.Machine._machineForRefinement(state, configuration: config)
        try machine.send(.read)
        return machine
    }
}
