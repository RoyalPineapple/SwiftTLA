import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InvalidActionDomainShape {
    private(set) var selected = 0

    @Action mutating func select(@In(Set(["alice"])) person: Int) {
        selected = person
    }
}
