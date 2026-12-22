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
        try #when(false)
    }

    @Action mutating func parameterUnique(@In(7...8) delta: Int) throws {
        x = 7
        unread = true
        y = x
        let divisor = y == delta ? 0 : 1
        result = y / divisor
        try #when(false)
    }

    @Action mutating func literalRepeated() throws {
        x = 5
        x = 7
        unread = true
        y = x
        let divisor = y == 7 ? 0 : 1
        result = y / divisor
        try #when(false)
    }

    @Action mutating func parameterRepeated(@In(7...8) delta: Int) throws {
        x = 5
        x = 7
        unread = true
        y = x
        let divisor = y == delta ? 0 : 1
        result = y / divisor
        try #when(false)
    }

    @Action mutating func nested() throws {
        try #when(!unread)
        x = 4
        unread = true
        let route = try #oneOf(0...2)
        if route < 2 {
            if route == 0 {
                y = 1
                let divisor = y == 1 ? 0 : 1
                result = y / divisor
                try #when(false)
            } else {
                y = 2
                result = 23
            }
        } else {
            try #when(false)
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
