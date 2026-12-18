import SwiftTLA
import SwiftTLAMacros

/// The fair `toggle` can repeat forever before anyone sells. `sell` stays possible all along and nothing makes it happen.
@TLAModel
struct UnfairShop {
    private(set) var sold = false
    private(set) var lightOn = false

    @Action mutating func sell() throws {
        try #when(!sold)
        sold = true
    }

    @Fair @Action mutating func toggle() throws {
        try #when(!sold)
        lightOn.toggle()
    }

    @Temporal var eventuallySold: TemporalProperty { .eventually(sold) }
}

/// `blink` is fair, so the shop opens and closes forever. `sell` is possible only while the shop is open: weak fairness
/// on it would not help, strong fairness would.
@TLAModel
struct BlinkingShop {
    private(set) var sold = false
    private(set) var open = false

    @Fair @Action mutating func blink() throws {
        try #when(!sold)
        open.toggle()
    }

    @Action mutating func sell() throws {
        try #when(open && !sold)
        sold = true
    }

    @Temporal var eventuallySold: TemporalProperty { .eventually(sold) }
}

/// `BlinkingShop` with a strongly fair `sell`: the claim holds, and the report adds nothing.
@TLAModel
struct StronglyFairShop {
    private(set) var sold = false
    private(set) var open = false

    @Fair @Action mutating func blink() throws {
        try #when(!sold)
        open.toggle()
    }

    @Fair(.strong) @Action mutating func sell() throws {
        try #when(open && !sold)
        sold = true
    }

    @Temporal var eventuallySold: TemporalProperty { .eventually(sold) }
}
