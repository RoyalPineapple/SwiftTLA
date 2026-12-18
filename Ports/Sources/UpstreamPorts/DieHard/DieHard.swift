// Two water jugs can be filled, emptied, or poured into each other to measure a target quantity.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DieHard/DieHard.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct DieHardModel {
    private(set) package var big = 0
    private(set) package var small = 0

    @TLAName("FillSmallJug") @Action mutating func fillSmallJug() { small = 3 }
    @TLAName("FillBigJug") @Action mutating func fillBigJug() { big = 5 }
    @TLAName("EmptySmallJug") @Action mutating func emptySmallJug() { small = 0 }
    @TLAName("EmptyBigJug") @Action mutating func emptyBigJug() { big = 0 }

    @TLAName("SmallToBig") @Action mutating func smallToBig() {
        if big + small <= 5 {
            big = big + small
            small = 0
        } else {
            small = small - (5 - big)
            big = 5
        }
    }

    @TLAName("BigToSmall") @Action mutating func bigToSmall() {
        if big + small <= 3 {
            small = big + small
            big = 0
        } else {
            big = big - (3 - small)
            small = 3
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { (0...5).contains(big) && (0...3).contains(small) }
    @TLAName("NotSolved") @Invariant var notSolved: Bool { big != 4 }
}

package enum DieHardChecks {
    package typealias Run = DieHardModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        checking: [.TypeOK],
        expectingViolations: [.NotSolved])

    package static let scenarios = [upstream]
}
