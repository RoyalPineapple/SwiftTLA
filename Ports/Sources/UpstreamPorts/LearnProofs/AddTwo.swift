// Starting at zero, each step adds two and preserves evenness.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/LearnProofs/AddTwo.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct AddTwoModel {
    private(set) package var x = 0

    @TLAName("Next") @Action mutating func next() {
        x = x + 2
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { x >= 0 }

    @TLAName("Even") @Invariant var even: Bool { x % 2 == 0 }
}
