import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InitializerFieldIdentityModel {
    var origin: Int = oneOf(3...4)
    var decoy: Int = 4
    var copied: Int

    init() {
        copied = origin
    }

    @Action("Clear") mutating func clear() {
        copied = 0
    }
}
