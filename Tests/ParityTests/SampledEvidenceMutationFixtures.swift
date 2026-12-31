import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SampledEvidenceMutationModel {
    package let rejectedValue: Int
    private(set) var value = -1

    @Action mutating func choose(@In(Set([0, 1, 2])) value choice: Int) {
        value = choice
    }

    @TLAName("Allowed") @Invariant var allowed: Bool { value != rejectedValue }
}

@TLAModel
struct SampledOrderedEffects {
    @Outputs enum Output: Hashable, Sendable { case digit(value: Int) }
    private(set) var stage = 0

    @Action mutating func record() throws {
        try #when(stage < 2)
        let first = try #oneOf(0...1)
        outputs.digit(value: first)
        outputs.digit(value: 1 - first)
        stage += 1
    }

    @TLAName("BeforeTwo") @Invariant var beforeTwo: Bool { stage < 2 }
}
