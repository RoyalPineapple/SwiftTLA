import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AdditionAssignmentModel {
    var value: Int = oneOf(0...1)

    // Independent steps compose their writes in order. A PlusCal label assigns each variable at most once.
    @Action("advance") mutating func advance() {
        value += 1
        value += 9_223_372_036_854_775_807 - 3 + value * 2
    }
}
