import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScheduledWriteHistoryMatrix {
    private(set) var x: Int = 0
    private(set) var y: Int = 0
    private(set) var unread: Bool = false
    private(set) var result: Int = 0

    @Action mutating func literalUnique() throws {
        x = 7
        unread = true
        y = x
        let divisor = y == 7 ? 0 : 1
        result = y / divisor
    }

    @Action mutating func parameterUnique(@In(7...8) delta: Int) throws {
        x = 7
        unread = true
        y = x
        let divisor = y == delta ? 0 : 1
        result = y / divisor
    }

    @Action mutating func literalRepeated() throws {
        x = 5
        x = 7
        unread = true
        y = x
        let divisor = y == 7 ? 0 : 1
        result = y / divisor
    }

    @Action mutating func parameterRepeated(@In(7...8) delta: Int) throws {
        x = 5
        x = 7
        unread = true
        y = x
        let divisor = y == delta ? 0 : 1
        result = y / divisor
    }

    @Action mutating func nested() throws {
        try #when(!unread)
        let route = try #oneOf(0...2)
        try #when(route < 2)
        x = 4
        unread = true
        if route < 2 {
            if route == 0 {
                y = 1
                let divisor = y == 1 ? 0 : 1
                result = y / divisor
            } else {
                y = 2
                result = 23
            }
        } else {
            result = y / (x - x)
        }
    }
}

@TLAModel
struct GuardedDivisionChoices {
    private(set) var result = 0

    @Action mutating func divide() throws {
        let divisor = try #oneOf(0...2)
        try #when(divisor > 0)
        result = 6 / divisor
    }
}
