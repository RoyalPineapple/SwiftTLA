import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ActionDeclarationBindingModel {
    var value = 0

    @Action("putFirst") mutating func putFirst() { value = 1 }
    @Action("putSecond", fairness: SwiftTLA.ActionFairness.weak) mutating func putSecond() { value = 2 }
    @Action("reset") mutating func reset() { value = 0 }
}
