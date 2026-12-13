// Two threads can read the same counter before either writes. The second write loses an increment.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/bad.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true)
package enum SplitCounter {
    package struct State {
        @TLAName("pc") package var phase: [Int: FormalString]
        package var counter: Int = 0
        @TLAName("tmp") package var savedCounter: [Int: Int]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("GetCounter") case read(thread: Int)
        @TLAName("IncCounter") case write(thread: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "bad") { (scope: SpecificationScope) in
            let threads = IntRange(1, through: 2)
            let state = State.initially(in: scope,
                phase: .value(Dictionary<Int, FormalString>.mapping(over: threads) { _ in "start" }),
                savedCounter: .value(Dictionary<Int, Int>.mapping(over: threads) { _ in 0 }))

            Do(Action.Label.read, over: threads) { thread in
                Guard(state.phase[thread] == "start")
                state.phase[thread].set("inc")
                state.savedCounter[thread].set(state.counter)
            }
            Do(Action.Label.write, over: threads) { thread in
                Guard(state.phase[thread] == "inc")
                state.phase[thread].set("done")
                state.counter.set(state.savedCounter[thread] + 1)
            }

            // The read is invisible to the atomic counter. The write must perform the increment.
            let atomic = Instance(of: AtomicCounter.Machine.self) {}
            let atomicPhase = Dictionary<Int, FormalString>.mapping(over: threads) { thread in
                If(state.phase[thread] == "inc", then: "start", else: state.phase[thread])
            }
            Refinement("Refinement", instance: atomic) {
                Map(\.phase, projecting: atomicPhase)
                Map(\.counter, from: state.counter)
            }
        }
    }
}

package enum SplitCounterChecks {
    package typealias Run = SplitCounter.Machine.ValidationScenario
    package static let upstream = Run.run("Upstream", checking: [], expectingViolations: [.Refinement], deadlock: nil)
}
