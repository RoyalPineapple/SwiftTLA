import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OverlappingGuards {
    var value: Int = anyOf(0...2)

    @Process("choices") mutating func choices() async { await pick() }

    mutating func pick() {
        let choice = oneOf(3...5)
        if choice == 3 {
            require(value == 0)
        } else if choice == 4 {
            require(value < 2)
        } else {
            require(value == 1)
            require(1 / value > 0)
        }
        value = choice
    }
}
