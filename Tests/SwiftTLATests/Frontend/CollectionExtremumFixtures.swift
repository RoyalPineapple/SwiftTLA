import SwiftTLA
import SwiftTLAMacros

/// `min()!` and `max()!` in each place a model reads values: a computed property, a helper, invariants, an action's
/// guard and its body, on a `Set<Int>`, an `[Int]` and a range. `Drop` removes the least member with an array literal
/// given where a Set is expected.
///
/// Hand count. `members` goes {2, 5, 9} -> {5, 9} -> {9}. `Record` sets `low` to the least member and `high` to 4,
/// `listLow` to 3; before any `Record` the three are 0. `low` is 0 or the least member of a set reached so far:
/// 2 states with {2, 5, 9}, 3 with {5, 9}, 4 with {9}; 9 states. `Record` leaves each state (9 transitions) and
/// `Drop` each state with two or more members (5 transitions); 14 transitions.
@TLAModel
struct CollectionExtremes {
    private(set) var members: Set<Int> = [2, 5, 9]
    private(set) var list: [Int] = [7, 3, 8]
    private(set) var low = 0
    private(set) var high = 0
    private(set) var listLow = 0

    var spread: Int { members.max()! - members.min()! }

    static func least(_ values: Set<Int>) -> Int { values.min()! }

    @Invariant var lowBelowMembers: Bool { low <= members.min()! && spread >= 0 }
    @Invariant var listBounds: Bool { list.min()! == 3 && list.max()! == 8 }
    @Invariant var recorded: Bool { (high == 0 && listLow == 0) || (high == 4 && listLow == 3) }

    @TLAName("Record") @Action mutating func record() {
        low = Self.least(members)
        high = (1...4).max()!
        listLow = list.min()!
    }

    @TLAName("Drop") @Action mutating func drop() throws {
        try #when(members.max()! > members.min()!)
        members = members.subtracting([members.min()!])
    }
}

/// Swift's own `min(_:_:)`, `max(_:_:)` and `abs(_:)` on Ints, in a helper and in an action, as a port writes a pour.
///
/// Hand count. `level` starts at 0; `Pour` adds `min(3 - level, 2)`, so 0 -> 2 -> 3 and stays at 3. `Drain` sets `level`
/// to `max(level - 5, 0)`, which is 0. `offset` is `abs(level - 2)`. States: level 0, 2, 3; 3 states. `Pour` leaves each
/// state (3 transitions, one of them a stutter at 3) and `Drain` each state (3 transitions); 6 transitions.
@TLAModel
struct StandardIntFunctions {
    private(set) var level = 0

    static func poured(into level: Int) -> Int { min(3 - level, 2) }

    var offset: Int { abs(level - 2) }

    @Invariant var levelInRange: Bool { level >= 0 && level <= 3 && offset <= 2 && max(level, 3) == 3 }

    @TLAName("Pour") @Action mutating func pour() {
        level += Self.poured(into: level)
    }

    @TLAName("Drain") @Action mutating func drain() {
        level = max(level - 5, 0)
    }
}
