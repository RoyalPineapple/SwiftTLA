import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SampledEvidenceMutationModel {
    @TLADomain(IntRange(0, through: 3)) package let rejectedValue: Int
    private(set) var value = -1

    @Action mutating func choose(@In(Set([0, 1, 2])) value choice: Int) {
        value = choice
    }

    @TLAName("Allowed") @Invariant var allowed: Bool { value != rejectedValue }
}
