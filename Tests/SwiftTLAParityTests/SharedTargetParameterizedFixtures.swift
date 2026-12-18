import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SharedTargetParameterizedModel {
    private(set) var value = 0

    @Action("openDoor") mutating func openDoor(@In(Set([0, 1])) trigger: Int) {
        value = 1
    }
}
