import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OrderedFieldCopyModel {
    private(set) var x = 2
    private(set) var y = 3
    private(set) var z = 4

    // Independent steps compose their writes in order. A PlusCal label assigns each variable at most once.
    @Action mutating func copy() {
        y = x
        x = z
        z = y
    }

    @Action mutating func copyThenReset() {
        x = 7
        y = x
        x = 0
    }

    @Action mutating func resetThenCopy() {
        x = 7
        x = 0
        y = x
    }

    @Action mutating func accumulate() {
        y += 3
        x += y
    }

    @Action mutating func overflow() {
        x = 9_223_372_036_854_775_807
        x += y
    }
}
