import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true)
struct AbstractValueModel {
    private(set) var value: Int

    init() { value = 0 }

    @Action mutating func stay() {}
}

@TLAModel
struct InvalidGeneratedRefinementMapping {
    private(set) var count = 0

    @Action mutating func stay() {}
    @TLAName("Refines") @Refinement var abstract: AbstractValueModel { AbstractValueModel() }
}
