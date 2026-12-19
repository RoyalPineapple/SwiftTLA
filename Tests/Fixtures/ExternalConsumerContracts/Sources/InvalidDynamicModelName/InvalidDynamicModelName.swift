import SwiftTLA
import SwiftTLAMacros

let dynamicName: StaticString = "DynamicModelName"

@TLAName(dynamicName) @TLAModel
struct InvalidDynamicModelName {
    private(set) var count = 0

    @Action mutating func step() { count += 1 }
}
