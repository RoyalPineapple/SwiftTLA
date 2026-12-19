import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QualifiedCheckingAttributeControl {
    private(set) var value: Int = 0

    @SwiftTLAMacros.TLAName("AtMostZero") @SwiftTLAMacros.Invariant
    var atMostZero: Bool { value == 0 }

    @Action
    mutating func advance() { value = 1 }
}
