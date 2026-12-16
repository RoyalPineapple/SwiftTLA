import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InvalidStateDisplayLabel {
    @TLAName(label: "") var count = 0
    var value = 0

    @Action("step") mutating func step() { value = count }
}
