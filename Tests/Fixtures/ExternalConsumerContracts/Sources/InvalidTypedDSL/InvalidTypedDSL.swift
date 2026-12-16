import SwiftTLA
import SwiftTLAMacros

let dynamicArray = #spec("FirstDynamic") {}
let emptyArray = #spec("SecondEmpty") {}
let duplicateArray = #spec("ThirdDuplicate") {}
_ = (dynamicArray, emptyArray, duplicateArray)

@TLAModel
struct InvalidActionDomainShape {
    var selected = 0

    @Action("select") mutating func select(@In(Set(["alice"])) person: Int) {
        selected = person
    }
}

@TLAModel
struct UnboundedActionDomain {
    var selected = 0

    @Action("select") mutating func select(person: Int) {
        selected = person
    }
}
