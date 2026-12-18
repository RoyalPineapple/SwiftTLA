import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OrderedUpdateLesson {
    private(set) var left = 1
    private(set) var right = 2

    @Action("copy") mutating func copy() {
        left = right
        right = left
    }

    @Action("swapSavingLeft") mutating func swapSavingLeft() {
        let originalLeft = left
        left = right
        right = originalLeft
    }

    @Action("swapSavingRight") mutating func swapSavingRight() {
        let originalRight = right
        right = left
        left = originalRight
    }

    @Action("alternatives") mutating func alternatives() throws {
        let option = try oneOf(3...4)
        try require(option == 3 ? left < right : right > 0)
        left = option
    }

    @Action("priority") mutating func priority() {
        if left < right { left = 3 }
        else if right > 0 { left = 4 }
    }

    @Action("refused") mutating func refused() throws {
        left = 3
        try require(left < right)
    }
}
