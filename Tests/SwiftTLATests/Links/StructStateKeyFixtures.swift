import SwiftTLA
import SwiftTLAMacros

/// Two lamps, and the author's own `==` looks at the first alone.
@TLAModel
struct HalfComparedLamps {
    var hall = false
    var porch = false

    @Action mutating func flipHall() { hall = !hall }
    @Action mutating func flipPorch() { porch = !porch }
}

extension HalfComparedLamps: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.hall == rhs.hall }
}
