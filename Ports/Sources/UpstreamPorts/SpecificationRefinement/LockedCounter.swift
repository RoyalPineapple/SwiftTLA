// A lock spans the read and the write. Erasing it gives a behavior of the split counter.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/good.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum LockedCounter {
    package struct State {
        @TLAName("pc") package var phase: [Int: FormalString]
        package var counter: Int = 0
        @TLAName("tmp") package var savedCounter: [Int: Int]
        @TLAName("lock") package var lockOwner: Int = 0
    }

    package enum Action: Hashable, Sendable {
        @TLAName("GetCounter") case read(thread: Int)
        @TLAName("IncCounter") case write(thread: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "good") { (scope: SpecificationScope) in
            let threads = IntRange(1, through: 2)
            let state = State.initially(in: scope,
                phase: .value(Dictionary<Int, FormalString>.mapping(over: threads) { _ in "start" }),
                savedCounter: .value(Dictionary<Int, Int>.mapping(over: threads) { _ in 0 }))

            Do(Action.Label.read, over: threads) { thread in
                Guard(state.phase[thread] == "start")
                Guard(state.lockOwner == 0)
                state.lockOwner.set(thread)
                state.phase[thread].set("inc")
                state.savedCounter[thread].set(state.counter)
            }
            Do(Action.Label.write, over: threads) { thread in
                Guard(state.phase[thread] == "inc")
                Guard(state.lockOwner == thread)
                state.lockOwner.set(0)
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
            let split = Instance(of: SplitCounter.Machine.self) {}
            Refinement("RefinesBad", instance: split) {
                Map(\.phase, from: state.phase)
                Map(\.counter, from: state.counter)
                Map(\.savedCounter, from: state.savedCounter)
            }
        }
    }
}

package enum LockedCounterChecks {
    package typealias Run = LockedCounter.Machine.ValidationScenario
    package static let upstream = Run.run("Upstream", checking: [.Refinement, .RefinesBad], deadlock: nil)
}
