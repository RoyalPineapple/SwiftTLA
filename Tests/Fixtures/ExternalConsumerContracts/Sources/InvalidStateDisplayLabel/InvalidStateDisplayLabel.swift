import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InvalidStateDisplayLabel {
    @TLAName(label: "") private(set) var count = 0
    private(set) var value = 0

    @Action("step") mutating func step() { value = count }
}
