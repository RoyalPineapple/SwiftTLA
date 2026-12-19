import SwiftTLA
import Testing
import UpstreamPorts

/// GetValue reads its key from the request in `args`. The request type holds `nil`, `<<k>>` or `<<k, v>>`, so an empty
/// argument list or a first argument that is not a key cannot be built. `GetReq` is the only step that enters
/// `get_value`, and it always stores a key; every reachable GetValue state stores a key.
struct BoundedBTreeCorpusReadFailureTests {
    @Test("GetValue answers a key request from the tree")
    func keyRequest() throws {
        let machine = try read(.key(1))
        #expect(machine.state.ret == .atom(.missing))
        #expect(machine.state.state == .ready)
    }

    @Test("GetValue with a non-read request leaves the reply unset and returns to ready", arguments: [
        BoundedBTree.Argument.noArguments, .entry(key: 1, value: .x),
    ])
    func absentArguments(_ request: BoundedBTree.Argument) throws {
        let machine = try read(request)
        #expect(machine.state.ret == .atom(.absent))
        #expect(machine.state.state == .ready)
    }

    @Test("Every reachable GetValue state carries a key request")
    func reachableRequests() throws {
        let configuration = BoundedBTree.Machine.Configuration(maxKey: 1, maxNode: 2, capacity: 2, values: [.x])
        let report = try BoundedBTree.Machine.makeMachine(configuration: configuration).checkReport(
            properties: [], checkDeadlock: false, maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Exploration did not finish: \(report)")
            return
        }
        let requests = graph.transitions.keys.map(\.state).filter { $0.state == .get }
        try #require(!requests.isEmpty)
        for request in requests {
            #expect(request.args == .key(1))
        }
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
