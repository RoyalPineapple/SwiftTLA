import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BoundChoiceDepletionModel {
    private(set) var picked: Int = 0
    private(set) var source: Set<Int> = [1, 2, 3]

    @Action("pick") mutating func pick() throws {
        let selected = try oneOf(source)
        picked = selected
        source.remove(selected)
    }
}
