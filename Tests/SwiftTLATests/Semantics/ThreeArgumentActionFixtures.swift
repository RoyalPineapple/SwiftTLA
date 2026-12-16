import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ThreeArgumentActionModel {
    var value: Int = 0

    @Action("transfer")
    mutating func transfer(@In(Set([2])) source: Int, @In(Set([10, 20])) destination: Int,
                           @In(Set([100, 200, 300])) amount: Int) {
        require(value == 0)
        value = amount - destination + source
    }

    @Action("blocked")
    mutating func blocked(@In(Set([2])) source: Int, @In(Set<Bool>([])) admitted: Bool) {
        require(admitted)
        value = source
    }
}
