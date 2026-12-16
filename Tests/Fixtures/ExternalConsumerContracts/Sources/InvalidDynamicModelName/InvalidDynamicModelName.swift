import SwiftTLA
import SwiftTLAMacros

let dynamicName: StaticString = "DynamicModelName"

@TLAModel(named: dynamicName)
struct InvalidDynamicModelName {
    var count = 0

    @Action("step") mutating func step() { count += 1 }
}
