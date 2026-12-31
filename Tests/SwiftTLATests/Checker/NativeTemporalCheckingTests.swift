import SwiftTLA
import SwiftTLAMacros
import Testing

struct NativeTemporalCheckingTests {
    @Test("Native temporal counterexamples retain replayable typed states and actions")
    func counterexampleRetainsTypedTransitions() throws {
        let machine = try UnreachableCounter(configuredWith: .init())
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10)
        let results = graph.temporalResults
        let result = try #require(results[.ReachesTwo])
        #expect(result.status == .violated)
        #expect(result.reason == .violatingFairLasso)
        let trace = try #require(result.witness)
        #expect(graph.initialStates.contains(try #require(trace.prefix.first)))
        #expect(trace.cycle.first == trace.cycle.last)
        #expect(trace.cycleActions.contains(.advance))
        for (states, actions) in [(trace.prefix, trace.prefixActions), (trace.cycle, trace.cycleActions)] {
            #expect(states.count == actions.count + 1)
            for (source, step) in zip(states, zip(actions, states.dropFirst())) {
                let (action, target) = step
                if let action {
                    #expect(graph.transitions[source]?.contains { $0.action == action && $0.target == target } == true)
                } else {
                    #expect(source == target)
                }
            }
        }
    }
}

/// The counter alternates between 0 and 1 forever, so a fair behaviour never reaches 2.
@TLAModel
struct UnreachableCounter {
    private(set) var count: Int = 0

    @Fair @Action mutating func advance() {
        count = 1 - count
    }

    @TLAName("ReachesTwo") @Temporal var reachesTwo: TemporalProperty { .eventually(count == 2) }
}
