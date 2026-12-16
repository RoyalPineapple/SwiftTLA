import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SharedTargetParameterizedModel {
    var value = 0

    @Action("openDoor") mutating func openDoor(@In(Set([0, 1])) trigger: Int) {
        value = 1
    }
}
