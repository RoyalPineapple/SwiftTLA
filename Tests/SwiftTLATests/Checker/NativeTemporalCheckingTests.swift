import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros
import Testing

struct NativeTemporalCheckingTests {
    @Test("Native temporal counterexamples retain replayable typed states and actions")
    func counterexampleRetainsTypedTransitions() throws {
        let machine = try UnreachableCounter.Machine.makeMachine()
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

@TLAModel(.fixture)
private enum UnreachableCounter {
    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "UnreachableCounter") { state in
            Algorithm("counter", label: "Counter", fairness: .weak) {
                While(Action.advance, true) {
                    Assign(state.count, to: 1 - state.count)
                }
                Eventually("ReachesTwo", state.count == 2)
            }
        }
    }
}
