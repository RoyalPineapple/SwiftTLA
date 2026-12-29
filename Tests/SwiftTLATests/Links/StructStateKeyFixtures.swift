import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PorchLamp {
    private(set) var lit = false

    @Action mutating func flip() { lit = !lit }
}

/// The holder's application equality ignores its owned lamp.
@TLAModel
struct HalfComparedLamps {
    private(set) var hall = false
    @Owned private(set) var porch = PorchLamp()

    @Action mutating func flipHall() { hall = !hall }
    @Action mutating func flipPorch() { porch.flip() }
}

extension HalfComparedLamps: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.hall == rhs.hall }
}
