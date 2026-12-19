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
