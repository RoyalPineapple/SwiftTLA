import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OrderedUpdateLesson {
    private(set) var left = 1
    private(set) var right = 2

    @Action mutating func copy() {
        left = right
        right = left
    }

    @Action mutating func swapSavingLeft() {
        let originalLeft = left
        left = right
        right = originalLeft
    }

    @Action mutating func swapSavingRight() {
        let originalRight = right
        right = left
        left = originalRight
    }

    @Action mutating func alternatives() throws {
        let option = try oneOf(3...4)
        try require(option == 3 ? left < right : right > 0)
        left = option
    }

    @Action mutating func priority() {
        if left < right { left = 3 }
        else if right > 0 { left = 4 }
    }

    @Action mutating func refused() throws {
        left = 3
        try require(left < right)
    }
}
