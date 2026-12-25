import SwiftTLA
import SwiftTLAMacros

/// A lamp two holders deep: only the innermost struct changes when it flips.
@TLAModel
struct ShelfLamp {
    private(set) var on = false

    @Action mutating func flip() { on = !on }
}

@TLAModel
struct LampShelf {
    @Owned private(set) var lamp = ShelfLamp()

    @Action mutating func flip() { lamp.flip() }
}

@TLAModel
struct LampRoom {
    @Owned private(set) var shelf = LampShelf()

    @Action mutating func flip() { shelf.flip() }
}
