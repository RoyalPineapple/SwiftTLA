import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ParameterizedWrites {
    private(set) var x: Int = 0
    private(set) var y: Int = 0
    private(set) var z: Int = 0

    @Action("advance") mutating func advance(@In(1...1) delta: Int) {
        x = 1
        x = 1
        y = x
        x = y + delta
    }

    @Action("distinct") mutating func distinct(@In(1...1) delta: Int) {
        x = 0
        x = 1
        y = x
        x = y + delta
    }

    @Action("overflow") mutating func overflow(@In(9223372036854775807...9223372036854775807) delta: Int) {
        x = 1
        x = 1
        y = x
        x = y + delta
    }

    @Action("disabled") mutating func disabled(@In(9223372036854775806...9223372036854775807) delta: Int) throws {
        x = 1
        x = 1
        y = x
        x = y + delta
        try require(false)
        x = 99
    }

    @Action("branch") mutating func branch(@In(1...2) delta: Int) {
        if delta == 1 {
            x = 1
        } else {
            x = 2
        }
        x += 1
        y = x
        x = y + delta
    }
}

@TLAModel
struct DirectCopyWrites {
    private(set) var first: Int = 1
    private(set) var second: Int = 1
    private(set) var x: Int = 0
    private(set) var y: Int = 0

    @Process("copies")
    private static func copies() async throws {
        try await copy()
    }

    private mutating func copy() {
        x = second
        y = x
        first = y
    }
}
