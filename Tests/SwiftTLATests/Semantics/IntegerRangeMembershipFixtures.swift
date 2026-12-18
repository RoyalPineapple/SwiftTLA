import SwiftTLA
import SwiftTLAMacros

/// Asks whether a value lies in an `Int` range. The failure actions divide by `zero` inside the range or its bounds.
@TLAModel
struct IntegerRangeMembershipModel {
    package let lower: Int
    package let upper: Int
    package let value: Int

    private(set) var result = false
    private(set) var zero = 0

    // Half-open, so the range is empty when `upper` is one below `lower`.
    @Action mutating func check() { result = (lower..<upper + 1).contains(value) }

    @Action mutating func large() { result = (0...Int.max).contains(value) }

    @Action mutating func overflow() { result = (0...Int.max).contains(1 / zero) }

    @Action mutating func candidateFailure() { result = (1..<1).contains(1 / zero) }

    @Action mutating func lowerFailure() { result = ((1 / zero)...Int.max).contains(value) }

    @Action mutating func upperFailure() { result = (0...(1 / zero)).contains(value) }
}
