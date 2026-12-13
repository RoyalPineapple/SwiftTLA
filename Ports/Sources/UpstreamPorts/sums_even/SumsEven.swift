// The configured check doubles each natural number in a finite range and checks that the result
// is even.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/sums_even/sums_even.tla

import SwiftTLA
import SwiftTLAMacros

/// The published MC_sums_even configuration checks a theorem as an assumption.
@TLAModel
package enum SumsEvenModel {
    package struct Configuration {
        @TLAName("MaxNat") package let maximum: Int
    }

    package static var spec: TLASpec {
        #spec(configuration: Configuration.self, named: "MC_sums_even") { config in
            Extends(.naturals)
            Assume(config.maximum >= 0 && IntRange(0, through: config.maximum).allSatisfy { x in
                (x.expr + x.expr).modulo(2) == 0
            })
        }
    }
}

package enum SumsEvenChecks {
    package typealias Run = SumsEvenModel.ValidationScenario

    package static let published: Run = .init(name: "MC_sums_even", configuration: .init(maximum: 1_000_000))
    package static let small: Run = .init(name: "Small", configuration: .init(maximum: 9))
}
