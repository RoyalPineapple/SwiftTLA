// Two threads can read the same counter before either writes. The second write loses an increment.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/bad.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("bad") @TLAModel
package struct SplitCounter {
    @TLAName("pc") private(set) package var phase: TotalMap<Int, String> = TotalMap(keys: 1...2, repeating: "start")
    private(set) package var counter = 0
    @TLAName("tmp") private(set) package var savedCounter: TotalMap<Int, Int> = TotalMap(keys: 1...2, repeating: 0)

    @TLAName("GetCounter") @Action mutating func read(@In(1...2) thread: Int) throws {
        try #when(phase[thread] == "start")
        phase[thread] = "inc"
        savedCounter[thread] = counter
    }

    @TLAName("IncCounter") @Action mutating func write(@In(1...2) thread: Int) throws {
        try #when(phase[thread] == "inc")
        phase[thread] = "done"
        counter = savedCounter[thread] + 1
    }

    // Reading is invisible in the atomic machine. Writing must perform the increment.
    @TLAName("Refinement") @Refinement var atomic: AtomicCounter.State {
        .init(phase: phase.mapValues { $0 == "inc" ? "start" : $0 }, counter: counter)
    }
}

package enum SplitCounterChecks {
    package typealias Run = SplitCounter.Machine.ValidationScenario
    package static let upstream = Run.run("Upstream", checking: [], expectingViolations: [.Refinement], deadlock: nil)
}
