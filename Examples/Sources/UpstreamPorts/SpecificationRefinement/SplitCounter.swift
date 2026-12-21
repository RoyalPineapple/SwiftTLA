// Two threads can read the same counter before either writes. The second write loses an increment.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/bad.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("bad") @TLAModel
package struct SplitCounter {
    package enum Phase: String, CaseIterable, Hashable, Sendable {
        case start
        case increment = "inc"
        case done
    }

    @TLAName("pc") private(set) package var phase: TotalMap<Int, Phase> = TotalMap(keys: 1...2, repeating: Phase.start)
    private(set) package var counter = 0
    @TLAName("tmp") private(set) package var savedCounter: TotalMap<Int, Int> = TotalMap(keys: 1...2, repeating: 0)

    @TLAName("GetCounter") @Action mutating func read(@In(1...2) thread: Int) throws {
        try #when(phase[thread] == .start)
        phase[thread] = .increment
        savedCounter[thread] = counter
    }

    @TLAName("IncCounter") @Action mutating func write(@In(1...2) thread: Int) throws {
        try #when(phase[thread] == .increment)
        phase[thread] = .done
        counter = savedCounter[thread] + 1
    }

    // Reading is invisible in the atomic machine. Writing must perform the increment.
    @TLAName("Refinement") @Refinement var atomic: AtomicCounter {
        AtomicCounter(phase: SwiftTLA.formalProjection(phase.mapValues { $0 == .increment ? Phase.start : $0 }), counter: counter)
    }
}
