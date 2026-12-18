import SwiftTLA
import SwiftTLAMacros

/// A warehouse whose guard, step and invariants call helper functions declared in the model.
///
/// `total` takes a closure and is called with a closure in a step guard and in an invariant; one of those
/// closures reads a state variable. `stock` calls `total`. `digits` folds the shelves first to last, so an
/// export or a generated machine that folds them last to first breaks `AuditReadsTheShelvesInOrder`. No helper
/// parameter shares a name with a state variable: TLA+ does not let a definition's parameter hide a variable.
@TLAModel
struct HelperFunctionWarehouse {
    private(set) var shelves: [Int] = [1, 2]
    private(set) var shipped: Int = 0
    private(set) var counted: Int = 0

    /// The sum of `value` over the items, the first item first.
    static func total<Element>(_ items: [Element], of value: (Element) -> Int) -> Int {
        items.reduce(0) { sum, item in sum + value(item) }
    }

    /// The number of items on the shelves.
    static func stock(_ levels: [Int]) -> Int {
        total(levels) { level in level }
    }

    /// The shelf levels read as the digits of one number, the first shelf first.
    static func digits(_ levels: [Int]) -> Int {
        let base = 10
        return levels.reduce(0) { number, digit in number * base + digit }
    }

    @Action("restock") mutating func restock() throws {
        try require(Self.total(shelves) { level in level } < 4)
        shelves[0] = shelves[0] + 1
    }

    @Action("ship") mutating func ship() throws {
        try require(shelves[0] > 0 && shipped < 3)
        shelves[0] = shelves[0] - 1
        shipped += 1
    }

    @Action("audit") mutating func audit() { counted = Self.digits(shelves) }

    @Invariant("StockStaysBounded") var stockStaysBounded: Bool {
        Self.stock(shelves) <= 4 && Self.total(shelves) { level in level * shipped } <= 12
    }

    // The second shelf always holds two items, so a first-to-last fold ends in the digit 2.
    @Invariant("AuditReadsTheShelvesInOrder") var auditReadsTheShelvesInOrder: Bool {
        counted == 0 || counted % 10 == 2
    }
}
