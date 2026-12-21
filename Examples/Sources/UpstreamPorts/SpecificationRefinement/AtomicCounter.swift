// Two threads each increment a shared counter in one step.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecificationRefinement/abstract.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("abstract") @TLAModel
package struct AtomicCounter {
    package enum Phase: String, CaseIterable, Hashable, Sendable {
        case start
        case done
    }

    @TLAName("pc") private(set) package var phase: TotalMap<Int, Phase> = TotalMap(keys: 1...2, repeating: Phase.start)
    private(set) package var counter = 0

    @TLAName("Next") @Action mutating func increment(@In(1...2) thread: Int) throws {
        try #when(phase[thread] == .start)
        phase[thread] = .done
        counter += 1
    }
}
