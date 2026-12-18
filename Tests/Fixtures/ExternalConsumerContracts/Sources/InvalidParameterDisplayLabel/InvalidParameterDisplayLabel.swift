import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InvalidParameterDisplayLabel {
    @TLAName(label: "") let count: Int
    private(set) var value = 0

    @Action("step") mutating func step() { value = count }
}
