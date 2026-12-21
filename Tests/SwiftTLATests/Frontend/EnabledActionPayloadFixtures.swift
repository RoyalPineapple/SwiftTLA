import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct EnabledActionPayload {
    private(set) var value = 0

    @TLAName("Move") @Action mutating func move(@In(1...2) _ step: Int) throws {
        try #when(value == 0 && step != 2)
        value = step
    }

    @TLAName("MoveAvailability") @Invariant var available: Bool {
        isEnabled(.action(.move(step: 1))) == (value == 0)
            && !isEnabled(.action(.move(step: 2)))
            && !isEnabled(.action(.move(step: 3)))
    }
}
