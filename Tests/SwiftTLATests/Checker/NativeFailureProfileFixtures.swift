import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct IntegerPrefixFailureModel {
    private(set) var route = 0
    private(set) var selected = -1
    private(set) var result = 0
    private(set) var maximum: Int = Int.max

    @Action("pick") mutating func pick() {
        if route == 0 {
            selected = 0
            result = maximum + 1
        } else {
            selected = 1
        }
    }
}
