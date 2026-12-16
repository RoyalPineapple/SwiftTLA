import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct IntegerPrefixFailureModel {
    var route = 0
    var selected = -1
    var result = 0
    var maximum: Int = Int.max

    @Action("pick") mutating func pick() {
        if route == 0 {
            selected = 0
            result = maximum + 1
        } else {
            selected = 1
        }
    }
}
