// Two threads each increment a shared counter in one step.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/abstract.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true)
package enum AtomicCounter {
    package struct State {
        @TLAName("pc") package var phase: [Int: FormalString]
        package var counter: Int = 0
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Next") case increment(thread: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "abstract") { (scope: SpecificationScope) in
            let threads = IntRange(1, through: 2)
            let state = State.initially(in: scope,
                phase: .value(Dictionary<Int, FormalString>.mapping(over: threads) { _ in "start" }))

            Do(Action.Label.increment, over: threads) { thread in
                Guard(state.phase[thread] == "start")
                state.phase[thread].set("done")
                state.counter += 1
            }
        }
    }
}

package enum AtomicCounterChecks {
    package typealias Run = AtomicCounter.Machine.ValidationScenario
    package static let upstream = Run.run("Upstream", checking: [], deadlock: nil)
}
