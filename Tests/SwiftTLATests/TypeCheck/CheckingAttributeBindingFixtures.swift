import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QualifiedCheckingAttributeControl {
    private(set) var value: Int = 0

    @SwiftTLAMacros.Invariant("AtMostZero")
    var atMostZero: Bool { value == 0 }

    @Action("advance")
    mutating func advance() { value = 1 }
}
