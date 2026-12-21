// A lock spans the read and the write. Erasing it gives a behavior of the split counter.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/good.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("good") @TLAModel
package struct LockedCounter {
    package enum Phase: String, CaseIterable, Hashable, Sendable {
        case start
        case increment = "inc"
        case done
    }

    @TLAName("pc") private(set) package var phase: TotalMap<Int, Phase> = TotalMap(keys: 1...2, repeating: Phase.start)
    private(set) package var counter = 0
    @TLAName("tmp") private(set) package var savedCounter: TotalMap<Int, Int> = TotalMap(keys: 1...2, repeating: 0)
    @TLAName("lock") private(set) package var lockOwner = 0

    @TLAName("GetCounter") @Action mutating func read(@In(1...2) thread: Int) throws {
        try #when(phase[thread] == .start)
        try #when(lockOwner == 0)
        lockOwner = thread
        phase[thread] = .increment
        savedCounter[thread] = counter
    }

    @TLAName("IncCounter") @Action mutating func write(@In(1...2) thread: Int) throws {
        try #when(phase[thread] == .increment)
        try #when(lockOwner == thread)
        lockOwner = 0
        phase[thread] = .done
        counter = savedCounter[thread] + 1
    }

    // Reading is invisible in the atomic machine. Writing must perform the increment.
    @TLAName("Refinement") @Refinement var atomic: AtomicCounter {
        AtomicCounter(phase: SwiftTLA.formalProjection(phase.mapValues { $0 == .increment ? Phase.start : $0 }), counter: counter)
    }

    @TLAName("RefinesBad") @Refinement var split: SplitCounter {
        SplitCounter(phase: SwiftTLA.formalProjection(phase), counter: counter, savedCounter: savedCounter)
    }
}
