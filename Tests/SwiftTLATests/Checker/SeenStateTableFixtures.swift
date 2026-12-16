import SwiftTLA
import SwiftTLAMacros

/// A 150 by 150 grid walked right and up: 22,500 states, more than the seen-state table holds
/// before it grows, with every interior state reached along two edges.
@TLAModel
struct SeenStateGrid {
    var x: Int = 0
    var y: Int = 0

    @Action("right") mutating func right() {
        require(x < 149)
        x += 1
    }

    @Action("up") mutating func up() {
        require(y < 149)
        y += 1
    }
}
