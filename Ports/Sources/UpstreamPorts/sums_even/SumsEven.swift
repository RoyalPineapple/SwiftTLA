// The configured check doubles each natural number in a finite range and checks that the result
// is even.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/sums_even/sums_even.tla

import SwiftTLA
import SwiftTLAMacros

/// The published MC_sums_even configuration checks a theorem as an assumption.
@TLAName("MC_sums_even") @TLAModel
package struct SumsEvenModel {
    @TLAName("MaxNat") package let maximum: Int

    @Assumption var evenSums: Bool {
        maximum >= 0 && (0...maximum).allSatisfy { x in (x + x) % 2 == 0 }
    }
}

package enum SumsEvenChecks {
    package typealias Run = SumsEvenModel.ValidationScenario

    package static let published: Run = .init(name: "MC_sums_even", configuration: .init(maximum: 1_000_000))
    package static let small: Run = .init(name: "Small", configuration: .init(maximum: 9))
}
