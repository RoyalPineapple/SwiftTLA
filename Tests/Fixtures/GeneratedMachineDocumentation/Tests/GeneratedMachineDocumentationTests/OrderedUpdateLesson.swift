import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OrderedUpdateLesson {
    var left = 1
    var right = 2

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

    @Action("alternatives") mutating func alternatives() {
        let option = oneOf(3...4)
        require(option == 3 ? left < right : right > 0)
        left = option
    }

    @Action("priority") mutating func priority() {
        if left < right { left = 3 }
        else if right > 0 { left = 4 }
    }

    @Action("refused") mutating func refused() {
        left = 3
        require(left < right)
    }
}
