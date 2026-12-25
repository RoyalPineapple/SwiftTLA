@_spi(Checking) import SwiftTLA
import Testing
import UpstreamPorts

/// GetValue reads its key from the request in `args`. The request type holds `nil`, `<<k>>` or `<<k, v>>`, so an empty
/// argument list or a first argument that is not a key cannot be built. `GetReq` is the only step that enters
/// `get_value`, and it always stores a key; every reachable GetValue state stores a key, and GetValue refuses any other
/// request.
struct BoundedBTreeCorpusReadFailureTests {
    @Test("GetValue answers a key request from the tree")
    func keyRequest() throws {
        var machine = try machineAtGetValue(request: .key(1))
        try machine.send(.getValue)
        #expect(machine.state.ret == .atom(.missing))
        #expect(machine.state.phase == .ready)
    }

    @Test("GetValue refuses a request that is not a read", arguments: [
        BoundedBTree.Argument.noArguments, .entry(key: 1, value: .x),
    ])
    func absentArguments(_ request: BoundedBTree.Argument) throws {
        var machine = try machineAtGetValue(request: request)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "GetValue needs a key to read")) { try machine.send(.getValue) }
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
        let requests = graph.transitions.keys.map(\.state).filter { $0.phase == .getValue }
        try #require(!requests.isEmpty)
        for request in requests {
            #expect(request.args == .key(1))
        }
    }

    /// The initial machine moved to `get_value` with `arguments` as the request.
    private func machineAtGetValue(request arguments: BoundedBTree.Argument) throws -> BoundedBTree.Machine {
        let config = BoundedBTree.Machine.Configuration(maxKey: 1, maxNode: 1, capacity: 1, values: [.x])
        let initial = try BoundedBTree.Machine.makeMachine(configuration: config).state
        let state = BoundedBTree.Machine.State(isLeaf: initial.isLeaf, keysOf: initial.keysOf,
            childOf: initial.childOf, lastOf: initial.lastOf, valOf: initial.valOf,
            root: initial.root, focus: initial.focus, toSplit: initial.toSplit,
            op: initial.op, args: arguments, ret: initial.ret, phase: .getValue)
        return BoundedBTree.Machine._machineForRefinement(state, configuration: config)
    }
}
