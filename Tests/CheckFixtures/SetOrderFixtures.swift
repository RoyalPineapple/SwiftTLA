import SwiftTLA
import SwiftTLAMacros

// Tests over a collection without an order of its own. One member's test stops the program and every other member
// decides the answer at once, so Swift's early stop reaches the stopping member only when the hash order puts it
// first. The export asks every member's test to be defined, so TLC finds each of these whatever the order.

/// `contains(where:)` over a Set: 63 members match, the member 1 divides by zero.
@TLAModel
struct SetContainsTrap {
    private(set) var k = 0
    @Action mutating func bump() throws {
        try #when(k < 1)
        k += 1
    }
    @Invariant var someMatch: Bool { Set(0..<64).contains { x in x != 1 || 10 / (x - 1) > 0 } }
}

/// `allSatisfy` over a Set: 63 members fail, the member 1 divides by zero.
@TLAModel
struct SetAllSatisfyTrap {
    private(set) var k = 0
    @Action mutating func bump() throws {
        try #when(k < 1)
        k += 1
    }
    @Invariant var notAll: Bool { !Set(0..<64).allSatisfy { x in x == 1 && 10 / (x - 1) > 0 } }
}

/// A dictionary's values: 15 values match, the value 0 divides by zero.
@TLAModel
struct DictionaryValuesTrap {
    private(set) var table: [Int: Int] = [0: 1, 1: 0, 2: 1, 3: 1, 4: 1, 5: 1, 6: 1, 7: 1, 8: 1, 9: 1, 10: 1, 11: 1, 12: 1, 13: 1,
                                          14: 1, 15: 1]
    @Action mutating func clear() throws {
        try #when(!table.isEmpty)
        table = [:]
    }
    @Invariant var someValue: Bool { table.isEmpty || table.values.contains { v in v != 0 || 10 / v > 0 } }
}

/// The same in an assumption, which the check evaluates before any state.
@TLAModel
struct SetAssumptionTrap {
    let n: Int
    @Assumption var someMatch: Bool { Set(0..<n).contains { x in x != 1 || 10 / (x - 1) > 0 } }
}

/// Every member's test is defined: the `&&` keeps the division from the member 1.
@TLAModel
struct SetGuardedNoTrap {
    private(set) var k = 0
    @Action mutating func bump() throws {
        try #when(k < 1)
        k += 1
    }
    @Invariant var guarded: Bool { Set(0..<64).contains { x in x != 1 && 10 / (x - 1) > -100 } }
}
