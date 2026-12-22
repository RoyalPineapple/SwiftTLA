import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SwiftActionSpellingModel {
    private(set) var value = 0

    @TLAName("Drink") @Action mutating func café() { value = 1 }
    @TLAName("Other") @Action mutating func caf_() { value = 2 }
    @TLAName("Switch") @Action mutating func `switch`() { value = 3 }

    @TLAName("NoDrink") @Invariant var noDrink: Bool { value != 1 }
    @TLAName("NoOther") @Invariant var noOther: Bool { value != 2 }
    @TLAName("NoSwitch") @Invariant var noSwitch: Bool { value != 3 }
}
