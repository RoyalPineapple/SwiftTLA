// Two threads each increment a shared counter in one step.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/abstract.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("abstract") @TLAModel(refinementTarget: true)
package struct AtomicCounter {
    private(set) package var counter = 0

    // Upstream's Spec has no fairness, so every step may wait forever.
    @TLAName("thread") @Process
    private static func thread(@In(1...2) id: Int) async throws {
        try await increment(id)
    }

    @TLAName("start") @Unfair @Step private mutating func increment(_ id: Int) {
        counter += 1
    }
}
