import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScheduledWriteHistoryMatrix {
    var x: Int = 0
    var y: Int = 0
    var unread: Bool = false
    var result: Int = 0

    @Action("literalUnique") mutating func literalUnique() {
        x = 7
        unread = true
        y = x
        let divisor = y == 7 ? 0 : 1
        result = y / divisor
        require(false)
    }

    @Action("parameterUnique") mutating func parameterUnique(@In(7...8) delta: Int) {
        x = 7
        unread = true
        y = x
        let divisor = y == delta ? 0 : 1
        result = y / divisor
        require(false)
    }

    @Action("literalRepeated") mutating func literalRepeated() {
        x = 5
        x = 7
        unread = true
        y = x
        let divisor = y == 7 ? 0 : 1
        result = y / divisor
        require(false)
    }

    @Action("parameterRepeated") mutating func parameterRepeated(@In(7...8) delta: Int) {
        x = 5
        x = 7
        unread = true
        y = x
        let divisor = y == delta ? 0 : 1
        result = y / divisor
        require(false)
    }

    @Action("nested") mutating func nested() {
        require(!unread)
        x = 4
        unread = true
        let route = oneOf(0...2)
        if route < 2 {
            if route == 0 {
                y = 1
                let divisor = y == 1 ? 0 : 1
                result = y / divisor
                require(false)
            } else {
                y = 2
                result = 23
            }
        } else {
            require(false)
            result = y / (x - x)
        }
    }
}
