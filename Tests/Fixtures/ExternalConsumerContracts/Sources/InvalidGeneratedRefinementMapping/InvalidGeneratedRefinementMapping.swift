import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true)
struct AbstractValueModel {
    private(set) var value: Int

    init() { value = 0 }

    @Action("stay") mutating func stay() {}
}

@TLAModel
struct InvalidGeneratedRefinementMapping {
    private(set) var count = 0

    @Action("stay") mutating func stay() {}
    @Refinement("Refines") var abstract: AbstractValueModel.State { .init() }
}
