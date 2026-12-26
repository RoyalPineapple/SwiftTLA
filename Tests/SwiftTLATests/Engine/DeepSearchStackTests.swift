import Foundation
@testable import SwiftTLA
import Testing

/// The liveness searches run on whatever thread the check runs on, and a macOS worker thread has a 512 KB stack. Their
/// helpers may not use a stack frame for each state.
struct DeepSearchStackTests {
    /// Runs `search` on a thread with a worker thread's stack. A helper that recurses once for each state ends the
    /// process here instead of throwing.
    private func onWorkerStack<Value: Sendable>(_ search: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread { continuation.resume(with: Result { try search() }) }
            thread.stackSize = 512 * 1024
            thread.start()
        }
    }

    @Test("a walk that discovers 50,000 states in a row leaves the next root search a shallow stack")
    func componentsOfALongRing() async throws {
        let count = 50_000
        let components = try await onWorkerStack {
            try StronglyConnectedComponents.run(.init(successors: (1...count).map { [$0 % count + 1] })).components
        }
        #expect(components == 1)
    }

    @Test("The temporal checker splits a long chain into singleton groups on a worker stack")
    func longChain() async throws {
        let count = 20_000
        let fair = try await onWorkerStack {
            let transitions = Dictionary(uniqueKeysWithValues: (1..<count).map { source in
                (source, [GraphEdge(source: source, action: 1, target: source + 1)])
            })
            let checker = LivenessChecker<Int, Int, Int>(states: Set(1...count), transitions: transitions,
                fairness: [(1, false)], matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
            return try checker.hasFairBehavior(initialStates: [1])
        }
        #expect(fair)
    }

    /// The root leads into two arms of equal length that meet in one node, whose only edge goes back to the root.
    /// Choosing between the arms compares two walks that differ from their second node on.
    @Test("two equally long walks are compared without a frame for each node")
    func fairCycleThroughTwoLongArms() async throws {
        let arm = 6_000
        let meeting = 2 * arm + 2
        // Even nodes are the first arm and odd nodes from three the second. Either order of the root's edges must
        // give the first arm, which comes first in node order.
        for firstEdges in [[2, 3], [3, 2]] {
            var successors: [[Int]] = [firstEdges]
            for node in 2..<meeting { successors.append([min(node + 2, meeting)]) }
            successors.append([1])
            let problem = FairCycleProblem(
                edges: successors.map { $0.map { .init(target: $0, rank: 1, takes: []) } },
                strong: [], enabled: successors.map { _ in [] }, required: [], root: 1)
            let configuration = problem.configuration
            let cycle = try await onWorkerStack { try FairCycleSearch.run(configuration).cycle }
            #expect(cycle == [1] + (1...arm).map { 2 * $0 } + [meeting, 1])
        }
    }
}
