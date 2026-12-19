import SwiftTLA
import SwiftTLAMacros

/// The value each of the members 1 and 2 holds, keyed by member: each member starts from any subset of {1, 2},
/// independently of the other.
@TLAModel
struct IndependentLocalChoices {
    private(set) var choice: [Int: Set<Int>] = #anyOf(Dictionary.all(from: Set([1, 2]), to: Set.all(subsetsOf: Set([1, 2]))))

    @Action mutating func stay() throws { try #when(true) }
}
