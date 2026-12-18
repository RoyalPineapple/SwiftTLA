import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CollectionMemberBindingModel {
    private(set) var setResult: Swift.Set<Int> = []
    private(set) var arrayResult: [Int] = []

    private func Set(_ elements: [Int]) -> Swift.Set<Int> { Swift.Set([7]) }
    private func Array(_ elements: [Int]) -> [Int] { [8] }

    @Action("members")
    mutating func members() {
        setResult = Set([2, 4])
        arrayResult = Array([2, 4])
    }

    @Action("standard")
    mutating func standard() {
        setResult = Swift.Set([2, 4])
        arrayResult = Swift.Array([2, 4])
    }
}
