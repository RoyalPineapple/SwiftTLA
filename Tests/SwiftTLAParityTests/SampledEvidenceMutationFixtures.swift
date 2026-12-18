import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SampledEvidenceMutationModel {
    @TLADomain(IntRange(0, through: 3)) package let rejectedValue: Int
    private(set) var value = -1

    @Action("choose") mutating func choose(@In(Set([0, 1, 2])) value choice: Int) {
        value = choice
    }

    @Invariant("Allowed") var allowed: Bool { value != rejectedValue }
}
