// A lock spans the read and the write. Erasing it gives a behavior of the split counter.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/good.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("good") @TLAModel
package struct LockedCounter {
    private(set) package var counter = 0
    @TLAName("tmp") private(set) package var savedCounter: TotalMap<Int, Int> = TotalMap(keys: 1...2, repeating: 0)
    @TLAName("lock") private(set) package var lockOwner = 0

    // Upstream's Spec has no fairness, so every step may wait forever.
    @TLAName("thread") @Process
    private static func thread(@In(1...2) id: Int) async throws {
        try await read(id)
        try await write(id)
    }

    @TLAName("start") @Unfair @Step private mutating func read(_ id: Int) throws {
        try #when(lockOwner == 0)
        lockOwner = id
        savedCounter[id] = counter
    }

    @TLAName("inc") @Unfair @Step private mutating func write(_ id: Int) throws {
        try #when(lockOwner == id)
        lockOwner = 0
        counter = savedCounter[id] + 1
    }

    /// Reading is invisible in the atomic machine: a thread that has read is still at its start there.
    var atomicPosition: TotalMap<Int, String> {
        TotalMap(keys: 1...2) { id in position[id] == .finished ? "finished" : "start" }
    }

    var splitPosition: TotalMap<Int, String> {
        TotalMap(keys: 1...2) { id in position[id] == .finished ? "finished" : (position[id] == .write ? "inc" : "start") }
    }

    // Writing must perform the increment.
    @TLAName("Refinement") @Refinement var atomic: AtomicCounter {
        AtomicCounter(counter: counter, position: SwiftTLA.formalProjection(atomicPosition))
    }

    @TLAName("RefinesBad") @Refinement var split: SplitCounter {
        SplitCounter(counter: counter, savedCounter: savedCounter, position: SwiftTLA.formalProjection(splitPosition))
    }
}
