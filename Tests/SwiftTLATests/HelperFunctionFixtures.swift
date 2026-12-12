import SwiftTLA
import SwiftTLAMacros

/// A warehouse whose guard, step and invariants call helper functions declared in the model.
///
/// `total` takes a closure and is called with a closure in a step guard and in an invariant; one of those
/// closures reads a state variable. `stock` calls `total`. `digits` folds the shelves first to last, so an
/// export or a generated machine that folds them last to first breaks `AuditReadsTheShelvesInOrder`. No helper
/// parameter shares a name with a state variable: TLA+ does not let a definition's parameter hide a variable.
@TLAModel
enum HelperFunctionWarehouse {
    struct State {
        var shelves: [Int] = [1, 2]
        var shipped: Int = 0
        var counted: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case restock
        case ship
        case audit
    }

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

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "HelperFunctionWarehouse") { state in
            Do(Action.restock) {
                Guard(total(state.shelves) { level in level } < 4)
                state.shelves[1].set(state.shelves[1] + 1)
            }
            Do(Action.ship) {
                Guard(state.shelves[1] > 0 && state.shipped < 3)
                state.shelves[1].set(state.shelves[1] - 1)
                state.shipped += 1
            }
            Do(Action.audit) {
                state.counted.set(digits(state.shelves))
            }
            Invariant("StockStaysBounded") {
                stock(state.shelves) <= 4 && total(state.shelves) { level in level * state.shipped } <= 12
            }
            // The second shelf always holds two items, so a first-to-last fold ends in the digit 2.
            Invariant("AuditReadsTheShelvesInOrder") {
                state.counted == 0 || state.counted % 10 == 2
            }
        }
    }
}
