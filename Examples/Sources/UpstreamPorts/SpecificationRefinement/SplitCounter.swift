// Two threads can read the same counter before either writes. The second write loses an increment.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/bad.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("bad") @TLAModel(refinementTarget: true)
package struct SplitCounter {
    private(set) package var counter = 0
    @TLAName("tmp") private(set) package var savedCounter: TotalMap<Int, Int> = TotalMap(keys: 1...2, repeating: 0)

    // Upstream's Spec has no fairness, so every step may wait forever.
    @TLAName("thread") @Process
    private static func thread(@In(1...2) id: Int) async throws {
        try await read(id)
        try await write(id)
    }

    @TLAName("start") @Unfair @Step private mutating func read(_ id: Int) {
        savedCounter[id] = counter
    }

    @TLAName("inc") @Unfair @Step private mutating func write(_ id: Int) {
        counter = savedCounter[id] + 1
    }

    /// Reading is invisible in the atomic machine: a thread that has read is still at its start there.
    var atomicPosition: TotalMap<Int, String> {
        TotalMap(keys: 1...2) { id in position[id] == .finished ? "finished" : "start" }
    }

    // Writing must perform the increment.
    @TLAName("Refinement") @Refinement var atomic: AtomicCounter {
        AtomicCounter(counter: counter, position: SwiftTLA.formalProjection(atomicPosition))
    }
}
