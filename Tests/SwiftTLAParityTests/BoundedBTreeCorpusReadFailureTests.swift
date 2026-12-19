import SwiftTLA
import Testing
import UpstreamPorts

/// GetValue reads its key with force unwraps and an index, as the published operator reads `args[1]`. A request that
/// holds no key stops the process: the check catches the stop in a child process.
struct BoundedBTreeCorpusReadFailureTests {
    #if os(macOS) || os(Linux)
    @Test("GetValue stops the process when the request holds no argument list")
    func absentArguments() async {
        await #expect(processExitsWith: .failure) {
            BoundedBTreeCorpusReadFailureTests.read(.second(.absent))
        }
    }

    @Test("GetValue stops the process when the argument list is empty")
    func emptyArguments() async {
        await #expect(processExitsWith: .failure) {
            BoundedBTreeCorpusReadFailureTests.read(.first([]))
        }
    }

    @Test("GetValue stops the process when the first argument is not a key")
    func atomArgument() async {
        await #expect(processExitsWith: .failure) {
            BoundedBTreeCorpusReadFailureTests.read(.first([.second(.x)]))
        }
    }
    #endif

    /// Sends GetValue from the initial state with `arguments` as the request. A thrown error returns normally, so only a
    /// stop of the process fails the child.
    fileprivate static func read(_ arguments: BoundedBTree.Argument) {
        let config = BoundedBTree.Machine.Configuration(maxKey: 1, maxNode: 1, capacity: 1, values: [.x])
        guard let initial = try? BoundedBTree.Machine.makeMachine(configuration: config).state else { return }
        let state = BoundedBTree.Machine.State(isLeaf: initial.isLeaf, keysOf: initial.keysOf,
            childOf: initial.childOf, lastOf: initial.lastOf, valOf: initial.valOf,
            root: initial.root, focus: initial.focus, toSplit: initial.toSplit,
            op: initial.op, args: arguments, ret: initial.ret, state: .get)
        var machine = BoundedBTree.Machine._machineForRefinement(state, configuration: config)
        _ = try? machine.send(.read)
    }
}
