import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ThreeArgumentActionModel {
    private(set) var value: Int = 0

    @Action("transfer")
    mutating func transfer(@In(Set([2])) source: Int, @In(Set([10, 20])) destination: Int,
                           @In(Set([100, 200, 300])) amount: Int) throws {
        try require(value == 0)
        value = amount - destination + source
    }

    @Action("blocked")
    mutating func blocked(@In(Set([2])) source: Int, @In(Set<Bool>([])) admitted: Bool) throws {
        try require(admitted)
        value = source
    }
}
