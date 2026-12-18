import SwiftTLA
import SwiftTLAMacros

let dynamicArray = #spec("FirstDynamic") {}
let emptyArray = #spec("SecondEmpty") {}
let duplicateArray = #spec("ThirdDuplicate") {}
_ = (dynamicArray, emptyArray, duplicateArray)

@TLAModel
struct InvalidActionDomainShape {
    private(set) var selected = 0

    @Action("select") mutating func select(@In(Set(["alice"])) person: Int) {
        selected = person
    }
}

@TLAModel
struct UnboundedActionDomain {
    private(set) var selected = 0

    @Action("select") mutating func select(person: Int) {
        selected = person
    }
}
