import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InvalidActionDomainShape {
    private(set) var selected = 0

    @Action mutating func select(@In(Set(["alice"])) person: Int) {
        selected = person
    }
}

@TLAModel
struct UnboundedActionDomain {
    private(set) var selected = 0

    @Action mutating func select(person: Int) {
        selected = person
    }
}
