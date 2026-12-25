import SwiftTLA
import SwiftTLAMacros

/// min/max/abs on Ints, with negatives.
@TLAModel
struct Ext {
    private(set) var x = -3
    private(set) var y = 2
    private(set) var z = 0
    @Action mutating func a() throws {
        try #when(x < 3)
        x = x + 1
        z = max(z, abs(x) - y)
    }
    @Action mutating func b() throws {
        try #when(y > -3)
        y = min(y - 1, abs(x - 2))
    }
    @Action mutating func c() throws {
        try #when(abs(min(x, y)) <= 3 && z < 4)
        z = abs(z - max(x, y))
    }
    @Invariant var zSmall: Bool { z <= 6 }
}

/// @In values in place.
@TLAModel
struct Dial {
    private(set) var v = 0
    private(set) var n = 0
    @Action mutating func set(@In(1...3) to: Int) throws {
        try #when(n < 3)
        v = to
        n += 1
    }
    @Action mutating func pick(@In([2, 5]) k: Int) throws {
        try #when(v < 8)
        v = v + k
    }
}
